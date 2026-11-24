defmodule ReportesCm.Metrics do
  @moduledoc """
  Métricas semanales por campus, portadas del reporte operativo de Church Metrics
  (mismos umbrales). Funciones puras sobre `ReportesCm.Reports.CmRecord`.

  Qué categorías cuentan lo decide el admin (`Category.metric`): la asistencia de una
  reunión es la suma de las marcadas `:suma`, o el valor de la marcada `:total` si
  hay. Las de dinero nunca cuentan. Una semana "capturada" tiene al menos uno de
  esos valores (aunque sea 0): las demás no cuentan como 0. Un campo vacío dentro
  de una semana capturada sí es 0.

  shortcut: no incluye alcance de red por ventanas, estabilidad ni tamaño relativo
  (el reporte de CM sí); añadirlos cuando el resumen o el mapa los necesiten.
  """
  @max_gap_days 10
  @avg_window 4
  @trend_window 12
  @min_trend 6
  @tolerance_days 3
  @sustained_pct -25
  @sustained_weeks 8
  @sup_window 8
  @min_sup 6
  @signal_pct 20
  @min_abs 3

  @doc "Lunes de la semana (en la zona dada) a la que pertenece un instante UTC."
  def monday(%DateTime{} = at, tz) do
    date = at |> DateTime.shift_zone!(tz) |> DateTime.to_date()
    Date.add(date, 1 - Date.day_of_week(date))
  end

  @doc """
  Agrupa registros en semanas por campus: `%{campus_cm_id => [semana]}`, la más
  reciente primero. `categories` = `[%{cm_id:, metric:, supervision:, format:}]`.
  Cada semana: `%{monday, asistencia, supervision, parts: %{category_cm_id => valor}}`
  (suma los servicios de la semana; `parts` solo trae las categorías que cuentan).
  """
  def weekly(records, categories, tz) do
    by_id = Map.new(categories, &{&1.cm_id, &1})
    keys = Map.new(categories, &{&1.cm_id, bucket(&1)})

    records
    |> Enum.filter(&keys[&1.category_cm_id])
    |> Enum.group_by(& &1.campus_cm_id)
    |> Map.new(fn {campus, recs} ->
      weeks =
        recs
        |> Enum.group_by(&monday(&1.service_at, tz))
        |> Enum.map(fn {monday, rs} ->
          parts =
            rs
            |> Enum.group_by(& &1.category_cm_id, & &1.value)
            |> Map.new(fn {k, v} -> {k, Enum.sum(v)} end)

          sum = fn bucket -> for({id, v} <- parts, keys[id] == bucket, do: v) |> Enum.sum() end
          totals? = Enum.any?(parts, fn {id, _} -> keys[id] == :total end)

          %{
            monday: monday,
            # Una categoría «total» ya trae la asistencia completa: manda sobre la suma.
            asistencia: if(totals?, do: sum.(:total), else: sum.(:suma)),
            supervision: for({id, v} <- parts, by_id[id].supervision, do: v) |> Enum.sum(),
            parts: parts
          }
        end)
        |> Enum.sort_by(& &1.monday, {:desc, Date})

      {campus, weeks}
    end)
  end

  @doc """
  Cómo cuenta una categoría: `:suma`, `:total` o `nil` (no cuenta). Las de dinero nunca
  cuentan; las que el admin no ha clasificado tampoco.
  """
  def bucket(%{format: "currency"}), do: nil
  def bucket(%{metric: metric}) when metric in [:suma, :total], do: metric
  def bucket(_), do: nil

  @doc "Valor de una semana para una métrica: `:asistencia` o el cm_id de una categoría."
  def value(week, :asistencia), do: week.asistencia
  def value(week, category_cm_id), do: Map.get(week.parts, category_cm_id, 0)

  @doc "Métricas de un campus a partir de sus semanas (la más reciente primero)."
  def campus([]), do: %{health: :no_data, weeks: 0}

  def campus([current | _] = weeks) do
    previous = previous(weeks)
    avg = avg(weeks)
    trend = trend(weeks)

    %{
      current: current.asistencia,
      weeks: length(weeks),
      monday: current.monday,
      change: change(current, previous),
      avg_diff_pct: with(%{diff_pct: d} <- avg, do: d),
      avg_gap?: avg == :gap,
      trend: trend,
      supervision: supervision(weeks),
      health: health(weeks, trend, avg)
    }
  end

  @doc "Estado de la red en la semana `monday`: totales y estado de cada campus."
  def network(weeks_by_campus, monday) do
    by_campus =
      Map.new(weeks_by_campus, fn {id, weeks} ->
        {id, weeks |> Enum.filter(&(Date.compare(&1.monday, monday) != :gt)) |> campus()}
      end)

    current =
      for {id, weeks} <- weeks_by_campus,
          w = Enum.find(weeks, &(&1.monday == monday)),
          do: {id, w}

    prev =
      for {_id, weeks} <- weeks_by_campus,
          w = Enum.find(weeks, &(&1.monday == Date.add(monday, -7))),
          do: w

    sum = fn ws, k -> ws |> Enum.map(&Map.fetch!(&1, k)) |> Enum.sum() end
    cw = Enum.map(current, &elem(&1, 1))

    %{
      monday: monday,
      campuses: by_campus,
      captured: Enum.map(current, &elem(&1, 0)),
      totals: %{
        asistencia: sum.(cw, :asistencia),
        supervision: sum.(cw, :supervision),
        parts:
          Enum.reduce(cw, %{}, fn w, acc -> Map.merge(acc, w.parts, fn _, a, b -> a + b end) end)
      },
      previous_total: sum.(prev, :asistencia)
    }
  end

  defp previous([_]), do: nil

  defp previous([c, p | _]) do
    if Date.diff(c.monday, p.monday) <= @max_gap_days, do: p
  end

  defp change(_, nil), do: nil

  defp change(c, p) do
    diff = c.asistencia - p.asistencia
    pct = if p.asistencia != 0, do: diff * 100 / p.asistencia

    %{
      diff: diff,
      pct: pct,
      strong?: pct != nil and abs(pct) >= @signal_pct and abs(diff) >= @min_abs
    }
  end

  # Promedio de las 4 semanas anteriores; `:gap` si hay un hueco mayor a 10 días entre ellas.
  defp avg([current | rest]) do
    window = Enum.take(rest, @avg_window)

    gaps =
      [current | window]
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [a, b] -> Date.diff(a.monday, b.monday) end)

    cond do
      window == [] ->
        nil

      Enum.max(gaps) > @max_gap_days ->
        :gap

      true ->
        avg = Enum.sum(Enum.map(window, & &1.asistencia)) / length(window)
        if avg != 0, do: %{avg: avg, diff_pct: (current.asistencia - avg) * 100 / avg}
    end
  end

  # Regresión lineal sobre las semanas capturadas de las últimas 12 (mín. 6).
  defp trend([current | _] = weeks) do
    min_days = (@trend_window - 1) * 7 + @tolerance_days

    pts =
      for w <- weeks, Date.diff(current.monday, w.monday) <= min_days do
        {-round(Date.diff(current.monday, w.monday) / 7), w.asistencia}
      end

    n = length(pts)

    with true <- n >= @min_trend,
         sx = pts |> Enum.map(&elem(&1, 0)) |> Enum.sum(),
         sy = pts |> Enum.map(&elem(&1, 1)) |> Enum.sum(),
         sxy = pts |> Enum.map(fn {x, y} -> x * y end) |> Enum.sum(),
         sx2 = pts |> Enum.map(fn {x, _} -> x * x end) |> Enum.sum(),
         den = n * sx2 - sx * sx,
         avg_y = sy / n,
         true <- den != 0 and avg_y != 0 do
      slope = (n * sxy - sx * sy) / den
      min_x = pts |> Enum.map(&elem(&1, 0)) |> Enum.min()
      start_fit = avg_y - slope * (sx / n - min_x)
      pct = slope * -min_x * 100 / if(start_fit > 0, do: start_fit, else: avg_y)

      label =
        cond do
          pct >= 10 -> :up
          pct <= -10 -> :down
          true -> :flat
        end

      %{pct: pct, label: label, weeks: n}
    else
      _ -> nil
    end
  end

  defp supervision(weeks) do
    window = Enum.take(weeks, @sup_window)
    n = length(window)
    pct = if n > 0, do: Enum.count(window, &(&1.supervision > 0)) * 100 / n, else: 0

    status =
      cond do
        n < @min_sup -> :short
        pct >= 75 -> :consistent
        pct >= 50 -> :partial
        true -> :low
      end

    %{pct: pct, status: status}
  end

  # Racha de subidas consecutivas al inicio (aproxima `streak` del reporte de CM).
  defp rising_streak(weeks) do
    weeks
    |> Enum.map(& &1.asistencia)
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.take_while(fn [a, b] -> a > b end)
    |> length()
  end

  defp health(_weeks, nil, _avg), do: :no_history
  defp health(_weeks, _trend, :gap), do: :incomplete
  defp health(_weeks, _trend, nil), do: :no_history

  defp health(weeks, trend, %{diff_pct: d}) do
    cond do
      trend.pct <= @sustained_pct and trend.weeks >= @sustained_weeks -> :deteriorating
      trend.label == :down and rising_streak(weeks) >= 2 and d >= -5 -> :recovering
      trend.label == :down and d <= -10 -> :deteriorating
      trend.label == :down -> :watch
      trend.label == :up and d >= 0 -> :strong
      trend.label == :up and d <= -10 -> :watch
      trend.label == :flat and d >= 15 -> :improving
      trend.label == :flat and d <= -15 -> :watch
      true -> :stable
    end
  end
end
