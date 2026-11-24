defmodule ReportesCm.Reports.Checks do
  @moduledoc """
  Consultas que ayudan a decidir sobre un reporte ya leído: a qué reporte previo se refiere
  una corrección, qué valores había antes y si una cifra se sale de lo habitual del campus.
  Los umbrales son de la organización (`correction_window_days`, `outlier_factor`, `outlier_min_weeks`).
  """
  import Ecto.Query

  alias ReportesCm.ChurchMetrics.History
  alias ReportesCm.Repo

  @recent_weeks 8
  # Por debajo de esto una cifra nunca se considera atípica (de 2 a 6 no sorprende a nadie).
  @min_suspect 10

  @doc """
  Fecha del último reporte publicado por ese chat para ese campus, dentro de la ventana
  de corrección de la organización. `nil` si no hay.
  """
  def prior_date(org, chat_id, campus_cm_id) do
    since = DateTime.add(DateTime.utc_now(), -org.correction_window_days * 86_400)

    Repo.one(
      from rr in "report_records",
        join: r in "reports",
        on: r.id == rr.report_id,
        where:
          r.organization_id == type(^org.id, :binary_id) and r.chat_id == ^chat_id and
            rr.campus_cm_id == ^campus_cm_id and rr.status == "posted" and
            rr.inserted_at > ^since,
        order_by: [desc: rr.inserted_at],
        limit: 1,
        select: rr.date
    )
  end

  @doc "Último valor publicado por categoría para ese campus y fecha, sin contar `report_id`."
  def previous_values(org, report_id, campus_cm_id, date) do
    from(rr in "report_records",
      join: r in "reports",
      on: r.id == rr.report_id,
      where:
        r.organization_id == type(^org.id, :binary_id) and
          rr.report_id != type(^report_id, :binary_id) and
          rr.campus_cm_id == ^campus_cm_id and rr.date == ^date and rr.status == "posted",
      order_by: [asc: rr.inserted_at],
      select: {rr.category_cm_id, rr.value}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Cifras de `values` (`%{category_cm_id => n}`) mucho mayores que lo habitual del campus:
  más de `outlier_factor` veces la mediana de las últimas semanas anteriores a `date`.
  Sin `outlier_min_weeks` semanas de historial no se juzga. → `[%{category_cm_id, value, usual}]`.
  """
  def outliers(org, campus_cm_id, date, values) do
    week = History.week_reference(date)

    history =
      from(c in "cm_records",
        where:
          c.organization_id == type(^org.id, :binary_id) and c.campus_cm_id == ^campus_cm_id and
            c.week_reference < ^week and c.category_cm_id in ^Map.keys(values),
        group_by: [c.category_cm_id, c.week_reference],
        select: {c.category_cm_id, c.week_reference, sum(c.value)}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), &{elem(&1, 1), elem(&1, 2)})

    for {category, value} <- values,
        weeks = Map.get(history, category, []),
        length(weeks) >= org.outlier_min_weeks,
        usual = recent_median(weeks),
        value >= @min_suspect and value > org.outlier_factor * usual,
        do: %{category_cm_id: category, value: value, usual: round(usual)}
  end

  defp recent_median(weeks) do
    sorted =
      weeks
      |> Enum.sort_by(&elem(&1, 0), :desc)
      |> Enum.take(@recent_weeks)
      |> Enum.map(&(&1 |> elem(1) |> to_number()))
      |> Enum.sort()

    mid = div(length(sorted), 2)

    if rem(length(sorted), 2) == 1,
      do: Enum.at(sorted, mid),
      else: (Enum.at(sorted, mid - 1) + Enum.at(sorted, mid)) / 2
  end

  defp to_number(%Decimal{} = d), do: Decimal.to_float(d)
  defp to_number(n), do: n
end
