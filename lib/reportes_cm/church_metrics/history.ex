defmodule ReportesCm.ChurchMetrics.History do
  @moduledoc """
  Local copy of the Church Metrics record history.

  CM groups records into `week_reference`: Monday–Sunday weeks (UTC) numbered from
  its epoch (2696 = week of Monday 2021-09-06; verified against real records). Requested week by
  week because without a filter the API returns everything since 2021. Idempotent:
  repeating the sync updates by `cm_id`.
  """
  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.CmRecord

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
           inputs = records |> Enum.flat_map(&attrs(&1, org)) |> Enum.reject(&before?(&1, since)),
           %{status: :success} <- save(inputs) do
        {:cont, {:ok, total + length(inputs)}}
      else
        {:error, _} = error -> {:halt, error}
        %{} = result -> {:halt, {:error, {:bulk, result.errors}}}
      end
    end)
  end

  defp before?(%{service_at: at}, since), do: Date.compare(DateTime.to_date(at), since) == :lt

  defp save(inputs) do
    Ash.bulk_create(inputs, CmRecord, :upsert, authorize?: false, return_errors?: true)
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
