defmodule ReportesCm.Metrics do
  @moduledoc """
  Weekly metrics per campus, ported from Church Metrics' operational report
  (same thresholds). Pure functions over `ReportesCm.Reports.CmRecord`.

  Which categories count is the admin's choice (`Category.metric`): a meeting's attendance
  is the sum of those marked `:suma`, or the value of the one marked `:total` if
  there is one. Money categories never count. A "captured" week has at least one of
  those values (even if 0): the rest do not count as 0. An empty field within
  a captured week is 0.

  shortcut: does not include windowed network reach, stability or relative size
  (CM's report does); add them when the summary or the map need them.
  """
  @max_gap_days 10
  @avg_window 4
  @trend_window 12
  @min_trend 6
  @tolerance_days 3
  @sustained_pct -25
  @sustained_weeks 8
  @signal_pct 20
  @min_abs 3

  @doc "Monday of the week a calendar date belongs to."
  def monday_of(%Date{} = date), do: Date.add(date, 1 - Date.day_of_week(date))

  @doc "Monday of the week (in the given zone) a UTC instant belongs to."
  def monday(%DateTime{} = at, tz) do
    at |> DateTime.shift_zone!(tz) |> DateTime.to_date() |> monday_of()
  end

  @doc """
  Groups records into weeks per campus: `%{campus_cm_id => [week]}`, the most
  recent first. `categories` = `[%{cm_id:, metric:, format:}]`.
  Each week: `%{monday, asistencia, captured, parts: %{category_cm_id => value}}`
  (sums the week's services; `parts` carries every configured category, but only those with a bucket add to `asistencia`;
  a week whose parts all lack a bucket, e.g. money or independent categories only, is not `captured`).
  """
  def weekly(records, categories, tz) do
    keys = Map.new(categories, &{&1.cm_id, bucket(&1)})

    # Every configured category is kept in `parts`; only the ones with a bucket count as attendance.
    records
    |> Enum.filter(&Map.has_key?(keys, &1.category_cm_id))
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
            # A "total" category already carries the full attendance: it overrides the sum.
            asistencia: if(totals?, do: sum.(:total), else: sum.(:suma)),
            parts: parts,
            # Money alone is not a meeting's figure: such a week is not a week of attendance.
            captured: Enum.any?(parts, fn {id, _} -> keys[id] end)
          }
        end)
        |> Enum.sort_by(& &1.monday, {:desc, Date})

      {campus, weeks}
    end)
  end

  @doc """
  How a category counts: `:suma`, `:total` or `nil` (does not count). Money categories never
  count; neither do those the admin has not classified.
  """
  def bucket(%{format: "currency"}), do: nil
  def bucket(%{metric: metric}) when metric in [:suma, :total], do: metric
  def bucket(_), do: nil

  @doc "Value of a week for a metric: `:asistencia` or a category's cm_id."
  def value(week, :asistencia), do: week.asistencia
  def value(week, category_cm_id), do: Map.get(week.parts, category_cm_id, 0)

  @doc """
  Nullable value of a week for a metric: `nil` when the week has no record of it, so an absent
  value is never mistaken for a recorded 0. `:asistencia` is only recorded in a captured week.
  """
  def recorded(nil, _), do: nil
  def recorded(week, :asistencia), do: if(week.captured, do: week.asistencia)
  def recorded(week, category_cm_id), do: Map.get(week.parts, category_cm_id)

  @doc """
  Like-for-like change of a metric between `monday` and the week before: only campuses with a
  record of it in both weeks. `nil` when no campus qualifies; `pct` is `nil` when the base is 0.
  """
  def comparison(weeks_by_campus, monday, key \\ :asistencia) do
    previous = Date.add(monday, -7)
    at = fn weeks, day -> recorded(Enum.find(weeks, &(&1.monday == day)), key) end

    pairs =
      for {_id, weeks} <- weeks_by_campus,
          now = at.(weeks, monday),
          before = at.(weeks, previous),
          do: {now, before}

    if pairs != [] do
      now = Enum.sum_by(pairs, &elem(&1, 0))
      before = Enum.sum_by(pairs, &elem(&1, 1))

      %{
        campuses: length(pairs),
        current: now,
        previous: before,
        diff: now - before,
        pct: if(before != 0, do: (now - before) * 100 / before)
      }
    end
  end

  @doc """
  Tells apart the requested week from the campus's last recorded one: adds `recorded_this_week`
  and `weeks_since_record` (nil without attendance) to a `campus/1` result.
  """
  def recency(campus, monday) do
    last = campus[:monday]

    Map.merge(campus, %{
      recorded_this_week: last == monday,
      weeks_since_record: last && div(Date.diff(monday, last), 7)
    })
  end

  @doc "A campus's metrics from its weeks (most recent first); weeks without attendance are skipped."
  def campus(weeks), do: weeks |> Enum.filter(& &1.captured) |> do_campus()

  defp do_campus([]), do: %{health: :no_data, reason: :no_attendance_record, weeks: 0}

  defp do_campus([current | _] = weeks) do
    previous = previous(weeks)
    avg = avg(weeks)
    trend = trend(weeks)
    {health, reason} = classify(weeks, trend, avg)

    %{
      current: current.asistencia,
      weeks: length(weeks),
      monday: current.monday,
      change: change(current, previous),
      avg_diff_pct: with(%{diff_pct: d} <- avg, do: d),
      avg_gap?: avg == :gap,
      reference: with(%{} <- avg, do: Map.take(avg, [:avg, :weeks, :from, :to])),
      trend: trend,
      health: health,
      reason: reason
    }
  end

  @doc "Network status in week `monday`: totals and each campus's status."
  def network(weeks_by_campus, monday) do
    weeks_by_campus =
      Map.new(weeks_by_campus, fn {id, ws} -> {id, Enum.filter(ws, & &1.captured)} end)

    by_campus =
      Map.new(weeks_by_campus, fn {id, weeks} ->
        {id,
         weeks
         |> Enum.filter(&(Date.compare(&1.monday, monday) != :gt))
         |> campus()
         |> recency(monday)}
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
        parts:
          Enum.reduce(cw, %{}, fn w, acc -> Map.merge(acc, w.parts, fn _, a, b -> a + b end) end)
      },
      previous_total: sum.(prev, :asistencia),
      comparison: comparison(weeks_by_campus, monday)
    }
  end

  @doc """
  Network attendance for the `n` weeks ending at `monday`, oldest first, always summing the same
  campuses (those captured in `monday`) so the line moves with people, not with who reported.
  `covered` is how many of them have a captured week; below `campuses` the point is partial.
  """
  def network_trend(weeks_by_campus, monday, n \\ 12) do
    captured =
      Map.new(weeks_by_campus, fn {id, ws} ->
        {id, Map.new(Enum.filter(ws, & &1.captured), &{&1.monday, &1})}
      end)

    ids = for {id, by_monday} <- captured, Map.has_key?(by_monday, monday), do: id

    weeks =
      for i <- (n - 1)..0//-1 do
        m = Date.add(monday, -7 * i)
        found = for id <- ids, w = captured[id][m], do: w
        %{monday: m, total: Enum.sum_by(found, & &1.asistencia), covered: length(found)}
      end

    %{campuses: length(ids), weeks: weeks}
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

  # Average of the previous 4 weeks; `:gap` if there is a gap longer than 10 days between them.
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

        # A zero average is a recorded reference, not missing data; only its percentage is undefined.
        %{
          avg: avg,
          diff_pct: if(avg != 0, do: (current.asistencia - avg) * 100 / avg),
          weeks: length(window),
          from: List.last(window).monday,
          to: hd(window).monday
        }
    end
  end

  # Linear regression over the captured weeks of the last 12 (min. 6).
  defp trend([current | _] = weeks) do
    min_days = (@trend_window - 1) * 7 + @tolerance_days

    weeks_used = Enum.filter(weeks, &(Date.diff(current.monday, &1.monday) <= min_days))

    pts =
      for w <- weeks_used do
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

      %{
        pct: pct,
        label: label,
        weeks: n,
        from: Enum.min_by(weeks_used, & &1.monday, Date).monday,
        to: current.monday
      }
    else
      _ -> nil
    end
  end

  # Streak of consecutive increases at the start (approximates `streak` in CM's report).
  defp rising_streak(weeks) do
    weeks
    |> Enum.map(& &1.asistencia)
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.take_while(fn [a, b] -> a > b end)
    |> length()
  end

  # The single decision table: `{state, reason}`. The reason names the rule that fired, so the
  # state and its explanation cannot diverge. States describe recorded attendance only.
  defp classify(_weeks, nil, _avg), do: {:no_history, :trend_not_computable}
  defp classify(_weeks, _trend, :gap), do: {:incomplete, :gap_in_reference_weeks}
  defp classify(_weeks, _trend, nil), do: {:no_history, :no_reference_average}
  defp classify(_weeks, _trend, %{diff_pct: nil}), do: {:no_history, :reference_average_zero}

  defp classify(weeks, trend, %{diff_pct: d}) do
    cond do
      trend.pct <= @sustained_pct and trend.weeks >= @sustained_weeks ->
        {:deteriorating, :sustained_decline}

      trend.label == :down and rising_streak(weeks) >= 2 and d >= -5 ->
        {:recovering, :down_trend_with_recent_rises}

      trend.label == :down and d <= -10 ->
        {:deteriorating, :down_trend_below_reference}

      trend.label == :down ->
        {:watch, :down_trend}

      trend.label == :up and d >= 0 ->
        {:strong, :up_trend_at_or_above_reference}

      trend.label == :up and d <= -10 ->
        {:watch, :up_trend_below_reference}

      trend.label == :flat and d >= 15 ->
        {:improving, :flat_trend_above_reference}

      trend.label == :flat and d <= -15 ->
        {:watch, :flat_trend_below_reference}

      true ->
        {:stable, :within_normal_range}
    end
  end
end
