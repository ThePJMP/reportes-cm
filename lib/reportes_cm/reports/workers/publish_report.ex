defmodule ReportesCm.Reports.Workers.PublishReport do
  @moduledoc """
  Publishes to Church Metrics only the pending records. When all are
  `:posted`, the report becomes `:posted` and a reply goes to the group.
  """
  use Gettext, backend: ReportesCmWeb.Gettext
  use Oban.Worker, queue: :default, max_attempts: 10

  require Logger

  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.{Checks, Lang, Mapping, Notes, Reply, Report}
  alias ReportesCm.Setup.Leaders
  alias ReportesCm.WhatsApp.Waha

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"report_id" => id}, attempt: attempt, max_attempts: max}) do
    report = Ash.get!(Report, id, load: [:organization, :records], authorize?: false)

    with :ok <- publish_all(report) do
      :ok
    else
      {:error, :campus_unavailable} = error ->
        fail(report, error)

      {:error, _} = error when attempt >= max ->
        fail(report, error)

      error ->
        error
    end
  end

  # Retries exhausted: it becomes `:failed` (visible to the admin) and the leader is notified.
  defp fail(report, {:error, reason}) do
    Logger.error("No se pudo publicar el reporte #{report.id}: #{inspect(reason)}")

    Ash.update!(report, %{status: :failed, review: %{"error" => inspect(reason)}},
      authorize?: false
    )

    send_text(
      report,
      report.chat_id,
      Lang.run(report.organization, fn ->
        dgettext(
          "bot",
          "I could not publish your report to Church Metrics. An admin will review it."
        )
      end),
      report.message_id
    )

    :ok
  end

  defp publish_all(report) do
    if report.status != :received and report.status != :parsed do
      :ok
    else
      mapping = Mapping.load(report.organization)
      creds = %{email: report.organization.cm_email, api_key: report.organization.cm_api_key}

      errors =
        for %{status: :pending} = record <- report.records,
            {:error, reason} <- [publish(creds, mapping, record)],
            do: reason

      case errors do
        [] ->
          finish(report, mapping)
          :ok

        [reason | _] ->
          {:error, reason}
      end
    end
  end

  defp publish(creds, mapping, record) do
    case Enum.find(mapping.campuses, &(&1.cm_id == record.campus_cm_id)) do
      %{time_of_day: tod} = campus when not is_nil(tod) -> do_publish(creds, campus, record)
      _ -> {:error, :campus_unavailable}
    end
  end

  defp do_publish(creds, campus, record) do
    body = %{
      campus_id: record.campus_cm_id,
      category_id: record.category_cm_id,
      service_time_id: record.service_time_cm_id,
      service_date_time: "#{record.date}T#{campus.time_of_day}Z",
      service_timezone: campus.cm_timezone,
      value: record.value,
      replaces: true
    }

    with {:ok, %{"id" => cm_id}} <- Client.create_record(creds, body) do
      Ash.update!(record, %{cm_record_id: cm_id}, action: :mark_posted, authorize?: false)
      :ok
    end
  end

  defp finish(report, mapping) do
    report = Ash.update!(report, %{status: :posted}, authorize?: false)
    Oban.insert!(ReportesCm.Reports.Workers.SyncHistory.new(%{recent: true}))

    Oban.insert!(
      ReportesCm.Reports.Workers.StorePhoto.forward_job(report.organization, report.chat_id)
    )

    correction? = report.extraction["is_correction"] == true
    publish_notes(report, mapping)

    report.records
    |> Enum.group_by(&{&1.campus_cm_id, &1.date})
    |> Enum.each(fn {{campus_cm_id, date}, records} ->
      resolution = %{
        campus: Enum.find(mapping.campuses, &(&1.cm_id == campus_cm_id)),
        date: date,
        values: Map.new(records, &{&1.category_cm_id, &1.value}),
        correction?: correction?,
        previous:
          if(correction?,
            do: Checks.previous_values(report.organization, report.id, campus_cm_id, date),
            else: %{}
          )
      }

      send_text(
        report,
        report.chat_id,
        Lang.run(report.organization, fn -> Reply.captured(resolution, mapping) end),
        report.message_id
      )

      announce(report, resolution, mapping)
    end)
  end

  # Optional per organization; a failure is only logged (the report is already published).
  defp publish_notes(%{organization: %{publish_notes: true} = org} = report, mapping) do
    creds = %{email: org.cm_email, api_key: org.cm_api_key}

    for %{"campus_cm_id" => cm_id, "date" => date, "text" => text} <-
          get_in(report.review || %{}, ["notes"]) || [],
        %{time_of_day: tod} = campus when not is_nil(tod) <-
          [Enum.find(mapping.campuses, &(&1.cm_id == cm_id))] do
      case Notes.publish(creds, campus, Date.from_iso8601!(date), text) do
        :ok ->
          :ok

        {:error, reason} ->
          Logger.warning("No se pudo publicar la nota (#{cm_id}): #{inspect(reason)}")
      end
    end
  end

  defp publish_notes(_report, _mapping), do: :ok

  # If the leader reported privately, the summary is also published in the group.
  defp announce(%{organization: org, chat_id: chat_id} = report, resolution, mapping) do
    group = org.report_chat_id

    if group && group != chat_id do
      name = Leaders.find_by_chat(org.id, chat_id) |> then(&(&1 && &1.name))

      send_text(
        report,
        group,
        Lang.run(org, fn -> Reply.group(resolution, mapping, name) end),
        nil
      )
    end
  end

  defp send_text(report, chat_id, text, reply_to) do
    case Waha.send_text(report.organization, chat_id, text, reply_to) do
      {:ok, _} -> :ok
      {:error, error} -> Logger.warning("No se pudo contestar en WhatsApp: #{inspect(error)}")
    end
  end
end
