defmodule ReportesCm.ChurchMetrics.History do
  @moduledoc """
  Local copy of the Church Metrics record history.

  CM groups records into `week_reference` numbers. `week_reference/1` is a Monday–Sunday (UTC)
  approximation from the epoch 2696 = week of Monday 2021-09-06. CM computes the real one from the
  service time's `relation_to_sunday`, and for the Thursday-evening services of the demo
  organization it is one above the approximation (observed on records and notes: 2026-11-19 is
  2968, not 2967). Never derive a stored week from it: use the row's own `week_reference`, and
  read one week past the approximation. Requested week by
  week because without a filter the API returns everything since 2021. Idempotent:
  repeating the sync updates by `cm_id`. Each week is also reconciled: what CM no longer returns
  is removed locally and what changed value is logged in `CmRecordChange`.
  """
  require Ash.Query
  require Logger

  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.{CmNote, CmRecord, CmRecordChange}

  @epoch_week 2696
  @epoch_date ~D[2021-09-06]

  @doc "CM `week_reference` that contains `date`."
  def week_reference(%Date{} = date), do: @epoch_week + div(Date.diff(date, @epoch_date), 7)

  @history_weeks 26

  @doc "Start of a full sync: the last #{@history_weeks} weeks."
  def default_since(today \\ Date.utc_today()), do: Date.add(today, -7 * @history_weeks)

  @doc "Start for a short sync: the last 4 weeks (what changes after a report)."
  def recent, do: Date.add(Date.utc_today(), -28)

  @doc "Fetches and stores records from `since` until today. `{:ok, n_records}`."
  def sync(org, since \\ nil, today \\ Date.utc_today()) do
    since = since || default_since(today)
    org = Ash.load!(org, [:cm_api_key], authorize?: false)
    creds = %{email: org.cm_email, api_key: org.cm_api_key}

    # +1: CM files Thursday–Saturday ("Before Sunday") services one week above the approximation, so
    # the newest services sit in a week the plain formula never reaches (see moduledoc). The extra
    # week is empty when there is nothing; rows are still kept by their own `service_at`.
    Enum.reduce_while(week_reference(since)..(week_reference(today) + 1), {:ok, 0}, fn week,
                                                                                       {:ok,
                                                                                        total} ->
      with {:ok, records} <- Client.list_records(creds, week),
           all = Enum.flat_map(records, &attrs(&1, org)),
           inputs = Enum.reject(all, &before?(&1, since)),
           :ok <- save_week(org, week, since, all, inputs) do
        sync_notes(org, creds, week, since)
        {:cont, {:ok, total + length(inputs)}}
      else
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  # Notes are context for the assistant, never worth failing the numbers: a failure is only logged.
  # shortcut: upsert only; a note deleted in CM stays here, add reconciliation if that matters.
  defp sync_notes(org, creds, week, since) do
    case Client.list_notes(creds, week) do
      {:ok, rows} ->
        inputs =
          rows
          |> Enum.flat_map(&note_attrs(&1, org))
          |> Enum.reject(&before?(&1, since))

        Ash.bulk_create!(inputs, CmNote, :upsert, authorize?: false, return_errors?: true)

      {:error, error} ->
        Logger.warning("CM notes for week #{week} not synced (org #{org.id}): #{inspect(error)}")
    end
  end

  defp note_attrs(%{"id" => id, "text" => text} = n, org) when is_binary(text) do
    campus = get_in(n, ["campus", "id"]) || n["campus_id"]

    with true <- String.trim(text) != "" and is_integer(campus),
         {:ok, at, _} <- DateTime.from_iso8601(n["service_date_time"] || "") do
      [
        %{
          organization_id: org.id,
          cm_id: id,
          campus_cm_id: campus,
          service_at: at,
          week_reference: n["week_reference"],
          text: text
        }
      ]
    else
      _ -> []
    end
  end

  defp note_attrs(_, _), do: []

  defp before?(%{service_at: at}, since), do: Date.compare(DateTime.to_date(at), since) == :lt

  # One transaction per week: upsert, log what changed, drop what CM no longer returns.
  defp save_week(org, week, since, all, inputs) do
    since_at = DateTime.new!(since, ~T[00:00:00])

    existing =
      CmRecord
      |> Ash.Query.filter(
        organization_id == ^org.id and week_reference == ^week and service_at >= ^since_at
      )
      |> Ash.read!(authorize?: false)

    result =
      ReportesCm.Repo.transaction(fn ->
        log_changes(existing, inputs, all, org)

        case Ash.bulk_create(inputs, CmRecord, :upsert, authorize?: false, return_errors?: true) do
          %{status: :success} -> :ok
          result -> ReportesCm.Repo.rollback({:bulk, result.errors})
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:error, _} = error -> error
    end
  end

  # An empty answer for a week we hold records for is more likely a failure than a mass delete.
  defp log_changes(existing, _inputs, [], org) when existing != [] do
    Logger.warning(
      "CM returned no records for a week with #{length(existing)} local ones (org #{org.id}): not deleting"
    )
  end

  defp log_changes(existing, inputs, all, org) do
    new_values = Map.new(inputs, &{&1.cm_id, &1.value})
    api_ids = MapSet.new(all, & &1.cm_id)

    {gone, kept} = Enum.split_with(existing, &(not MapSet.member?(api_ids, &1.cm_id)))

    changes =
      Enum.flat_map(gone, &[change(&1, org, :deleted, nil)]) ++
        for r <- kept,
            new = new_values[r.cm_id],
            new != r.value,
            do: change(r, org, :updated, new)

    if changes != [] do
      Ash.bulk_create!(changes, CmRecordChange, :record, authorize?: false, return_errors?: true)
    end

    ids = Enum.map(gone, & &1.id)

    if ids != [] do
      CmRecord
      |> Ash.Query.filter(id in ^ids)
      |> Ash.bulk_destroy!(:destroy, %{}, authorize?: false, strategy: :atomic)
    end
  end

  defp change(record, org, kind, new_value) do
    %{
      organization_id: org.id,
      cm_id: record.cm_id,
      campus_cm_id: record.campus_cm_id,
      category_cm_id: record.category_cm_id,
      service_at: record.service_at,
      week_reference: record.week_reference,
      kind: kind,
      old_value: record.value,
      new_value: new_value
    }
  end

  # Records without a campus or category (should not exist) are skipped instead of aborting the sync.
  defp attrs(
         %{"id" => id, "campus" => %{"id" => campus}, "category" => %{"id" => category}} = r,
         org
       ) do
    with {:ok, at, _} <- DateTime.from_iso8601(r["service_date_time"] || ""),
         value when is_number(value) <- r["value"] do
      [
        %{
          organization_id: org.id,
          cm_id: id,
          campus_cm_id: campus,
          category_cm_id: category,
          service_time_cm_id: r["service_time_id"],
          service_at: at,
          timezone: r["service_timezone"],
          week_reference: r["week_reference"],
          value: value
        }
      ]
    else
      _ -> []
    end
  end

  defp attrs(_, _), do: []
end
