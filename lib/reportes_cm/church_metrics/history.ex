defmodule ReportesCm.ChurchMetrics.History do
  @moduledoc """
  Copia local del historial de registros de Church Metrics.

  CM agrupa los registros en `week_reference`: semanas lunes–domingo (UTC) numeradas desde
  su época (2696 = semana del lunes 2021-09-06; verificado contra los registros reales). Se pide semana por
  semana porque sin filtro la API devuelve todo desde 2021. Es idempotente:
  repetir el sync actualiza por `cm_id`.
  """
  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.CmRecord

  @epoch_week 2696
  @epoch_date ~D[2021-09-06]

  @doc "`week_reference` de CM que contiene `date`."
  def week_reference(%Date{} = date), do: @epoch_week + div(Date.diff(date, @epoch_date), 7)

  @doc "Trae las últimas `weeks` semanas (incluida la actual) y las guarda. `{:ok, n_registros}`."
  def sync(org, weeks \\ 13, today \\ Date.utc_today()) do
    org = Ash.load!(org, [:cm_api_key], authorize?: false)
    creds = %{email: org.cm_email, api_key: org.cm_api_key}
    current = week_reference(today)

    Enum.reduce_while((current - weeks + 1)..current, {:ok, 0}, fn week, {:ok, total} ->
      with {:ok, records} <- Client.list_records(creds, week),
           inputs = records |> Enum.flat_map(&attrs(&1, org)),
           %{status: :success} <- save(inputs) do
        {:cont, {:ok, total + length(inputs)}}
      else
        {:error, _} = error -> {:halt, error}
        %{} = result -> {:halt, {:error, {:bulk, result.errors}}}
      end
    end)
  end

  defp save(inputs) do
    Ash.bulk_create(inputs, CmRecord, :upsert, authorize?: false, return_errors?: true)
  end

  # Registros sin campus o categoría (no deberían existir) se omiten en vez de abortar el sync.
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
