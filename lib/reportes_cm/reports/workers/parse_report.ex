defmodule ReportesCm.Reports.Workers.ParseReport do
  @moduledoc """
  `Parser` reads the template and, if it does not recognize it, Claude extracts the counts; `Resolver` decides. Leaves pending records and enqueues
  `PublishReport`, or asks for review, or ignores the message. If Claude fails it returns
  `{:error, _}` and the report stays `:received` so Oban retries.
  """
  use Gettext, backend: ReportesCmWeb.Gettext
  use Oban.Worker, queue: :default, max_attempts: 10

  require Ash.Query
  require Logger

  alias ReportesCm.Reports.{
    Checks,
    Extractor,
    Learning,
    Limits,
    Mapping,
    Parser,
    Reply,
    Report,
    ReportRecord,
    Resolver
  }

  alias ReportesCm.Reports.Lang
  alias ReportesCm.Reports.Workers.PublishReport
  alias ReportesCm.Setup.{Campus, Leader, LeaderCampus, Leaders}
  alias ReportesCm.WhatsApp.Waha

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"report_id" => id}, attempt: attempt, max_attempts: max}) do
    report = Ash.get!(Report, id, load: :organization, authorize?: false)

    case if(report.status == :received, do: parse(report), else: :ok) do
      {:error, reason} when attempt >= max ->
        Logger.error("No se pudo leer el reporte #{id}: #{inspect(reason)}")
        update(report, %{status: :failed, review: %{"error" => inspect(reason)}})

        reply(
          report.organization,
          report,
          Lang.run(report.organization, fn ->
            dgettext("bot", "I could not read your report. An admin will review it.")
          end)
        )

      result ->
        result
    end
  end

  defp own_campus_ids(leader) do
    LeaderCampus
    |> Ash.Query.filter(leader_id == ^leader.id and requested == false)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.campus_id)
  end

  # Campuses of the leader who wrote (those the admin assigned).
  defp own_campuses(%{review: %{"allow_other_campus" => true}}, _mapping), do: []

  defp own_campuses(report, mapping) do
    with %Leader{} = leader <- Leaders.find_by_chat(report.organization_id, report.chat_id),
         [_ | _] = ids <- own_campus_ids(leader) do
      cm_ids =
        Campus
        |> Ash.Query.filter(id in ^ids)
        |> Ash.read!(authorize?: false)
        |> MapSet.new(& &1.cm_id)

      Enum.filter(mapping.campuses, &MapSet.member?(cm_ids, &1.cm_id))
    else
      _ -> []
    end
  end

  defp parse(%{organization: org} = report) do
    mapping = Mapping.load(org)

    with {:ok, extraction, usage} <- extract(report, mapping) do
      if extraction["source"] != "parser", do: Learning.suggest(org, extraction, mapping)

      attrs = %{
        extraction: extraction,
        input_tokens: usage.input_tokens,
        output_tokens: usage.output_tokens
      }

      case Resolver.resolve(
             extraction,
             mapping,
             report.received_at,
             own_campuses(report, mapping),
             &Checks.prior_date(org, report.chat_id, &1)
           ) do
        :ignore -> update(report, Map.put(attrs, :status, :ignored))
        results -> handle_results(report, org, mapping, attrs, results)
      end
    else
      # Balance, key or permissions: retrying will not help. Marked failed with the reason.
      # Text, per-leader report or budget limit: no tokens, to review.
      {:error, {:limit, reason}} ->
        update(report, %{status: :needs_review, review: %{"limit" => Atom.to_string(reason)}})
        reply(org, report, Lang.run(org, fn -> Reply.limit(reason) end))

      {:error, {:permanent, status, message}} ->
        Logger.error("Anthropic rechazó el reporte (#{status}): #{message}")
        update(report, %{status: :failed, review: %{"error" => message, "http" => status}})

      other ->
        other
    end
  end

  # Recognized template → no AI (0 tokens); everything else goes to Claude.
  # Already confirmed by the leader: the extraction is reused (no more AI spend).
  defp extract(
         %{review: %{"confirmed" => true}, extraction: %{} = extraction} = report,
         _mapping
       ),
       do:
         {:ok, extraction,
          %{input_tokens: report.input_tokens || 0, output_tokens: report.output_tokens || 0}}

  defp extract(report, mapping) do
    case Parser.parse(report.text, mapping) do
      {:ok, extraction} ->
        {:ok, extraction, %{input_tokens: 0, output_tokens: 0}}

      :fallback ->
        with :ok <- Limits.check(report) |> limit() do
          Extractor.extract(report.text, mapping)
        end
    end
  end

  defp limit(:ok), do: :ok
  defp limit({:error, reason}), do: {:error, {:limit, reason}}

  defp handle_results(report, org, mapping, attrs, results) do
    oks = for {:ok, resolution} <- results, do: resolution
    reviews = for {:needs_review, review} <- results, do: review

    Enum.each(reviews, fn review ->
      reply(org, report, Lang.run(org, fn -> Reply.needs_review(review) end))
    end)

    suspects = if confirmed?(report), do: [], else: suspects(org, mapping, oks)

    cond do
      suspects != [] ->
        # Nothing is published until the leader answers "sí" (`Reports.confirm_pending/2`).
        update(
          report,
          Map.merge(attrs, %{status: :needs_confirmation, review: %{"outliers" => suspects}})
        )

        reply(org, report, Lang.run(org, fn -> Reply.confirm(suspects) end))

      oks == [] ->
        update(report, Map.merge(attrs, %{status: :needs_review, review: review_map(reviews)}))

      true ->
        publish_ok(report, attrs, oks, reviews)
    end
  end

  defp confirmed?(report), do: get_in(report.review || %{}, ["confirmed"]) == true

  # Figures far above the campus's usual → `[%{"campus", "category", "value", "usual"}]`.
  defp suspects(org, mapping, oks) do
    for %{campus: campus, date: date, values: values} <- oks,
        out <- Checks.outliers(org, campus.cm_id, date, values) do
      %{
        "campus" => campus.name,
        "category" =>
          Enum.find_value(mapping.categories, &(&1.cm_id == out.category_cm_id && &1.name)),
        "value" => out.value,
        "usual" => out.usual
      }
    end
  end

  defp publish_ok(report, attrs, oks, reviews) do
    # All or nothing: a retry never duplicates records or leaves the report unpublished.
    ReportesCm.Repo.transaction(fn ->
      Enum.each(oks, &create_records(report, &1))
      update(report, Map.merge(attrs, %{status: :parsed, review: parsed_review(reviews, oks)}))
      Oban.insert!(PublishReport.new(%{report_id: report.id}))
    end)

    :ok
  end

  # Notes travel in `review` until PublishReport sends them to CM (if the organization asks for it).
  defp parsed_review(reviews, oks) do
    notes =
      for %{notes: text, campus: campus, date: date} <- oks,
          is_binary(text) and text != "",
          do: %{"campus_cm_id" => campus.cm_id, "date" => Date.to_iso8601(date), "text" => text}

    Map.put(review_map(reviews), "notes", notes)
  end

  defp create_records(report, %{campus: campus, date: date, values: values}) do
    for {category_cm_id, value} <- values do
      Ash.create!(
        ReportRecord,
        %{
          report_id: report.id,
          campus_cm_id: campus.cm_id,
          category_cm_id: category_cm_id,
          service_time_cm_id: campus.service_time_cm_id,
          date: date,
          value: value
        },
        authorize?: false
      )
    end
  end

  defp update(report, attrs) do
    report |> Ash.update!(attrs, authorize?: false)
    :ok
  end

  defp reply(org, report, text) do
    case Waha.send_text(org, report.chat_id, text, report.message_id) do
      {:ok, _} -> :ok
      {:error, error} -> Logger.warning("No se pudo contestar en WhatsApp: #{inspect(error)}")
    end
  end

  # Plain JSON for the `review` column.
  defp review_map(reviews) do
    items =
      for r <- reviews do
        %{
          "group" => r.group,
          "reasons" => Enum.map(r.reasons, &Atom.to_string/1),
          "sum" => r[:sum],
          "total" => r[:total],
          "unknown_roles" => r[:unknown_roles]
        }
      end

    %{"items" => items}
  end
end
