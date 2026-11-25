defmodule ReportesCm.ChurchMetrics.History do
  @moduledoc """
  Local copy of the Church Metrics record history.

  CM groups records into `week_reference`: Monday–Sunday weeks (UTC) numbered from
  its epoch (2696 = week of Monday 2021-09-06; verified against real records). Requested week by
  week because without a filter the API returns everything since 2021. Idempotent:
  repeating the sync updates by `cm_id`. Each week is also reconciled: what CM no longer returns
  is removed locally and what changed value is logged in `CmRecordChange`.
  """
  require Ash.Query
  require Logger

  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.{CmRecord, CmRecordChange}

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

    Enum.reduce_while(week_reference(since)..week_reference(today), {:ok, 0}, fn week,
                                                                                 {:ok, total} ->
      with {:ok, records} <- Client.list_records(creds, week),
           all = Enum.flat_map(records, &attrs(&1, org)),
           inputs = Enum.reject(all, &before?(&1, since)),
           :ok <- save_week(org, week, since, all, inputs) do
        {:cont, {:ok, total + length(inputs)}}
      else
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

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
