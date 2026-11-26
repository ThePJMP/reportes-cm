defmodule ReportesCm.MetricsTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Metrics

  @tz "America/Bogota"
  @cats [
    %{cm_id: 1, name: "Líderes", metric: :suma},
    %{cm_id: 2, name: "Supervisores", metric: :suma},
    %{cm_id: 3, name: "Invitados", metric: :suma},
    %{cm_id: 9, name: "Otra cosa", metric: :none}
  ]

  defp rec(campus, cat, day, value, hour \\ 15),
    do: %{
      campus_cm_id: campus,
      category_cm_id: cat,
      service_at: DateTime.new!(day, Time.new!(hour, 0, 0), "Etc/UTC"),
      value: value
    }

  # n weeks of attendance ending on Monday 2026-11-16, most recent first.
  defp weeks(values) do
    values
    |> Enum.reverse()
    |> Enum.with_index()
    |> Enum.map(fn {v, i} ->
      %{
        monday: Date.add(~D[2026-11-16], -7 * i),
        asistencia: v,
        parts: %{},
        captured: true
      }
    end)
  end

  test "weekly buckets by local Monday; attendance sums the categories marked suma; independent categories stay in parts" do
    records = [
      # Sunday 20:00 Bogotá = Monday 01:00 UTC: still in the week that ends
      rec(10, 1, ~D[2026-11-23], 20, 1),
      rec(10, 2, ~D[2026-11-23], 2, 1),
      rec(10, 1, ~D[2026-11-12], 10),
      rec(10, 3, ~D[2026-11-12], 4),
      # independent category (metric :none): kept in parts, but the week is not attendance
      rec(10, 9, ~D[2026-11-05], 4),
      # category the org never configured: ignored
      rec(10, 77, ~D[2026-11-05], 4)
    ]

    assert %{10 => [a, b, c]} = Metrics.weekly(records, @cats, @tz)
    assert %{monday: ~D[2026-11-02], asistencia: 0, parts: %{9 => 4}, captured: false} = c

    assert %{monday: ~D[2026-11-16], asistencia: 22, parts: %{1 => 20, 2 => 2}} =
             a

    assert %{monday: ~D[2026-11-09], asistencia: 14, parts: %{1 => 10, 3 => 4}} = b
  end

  test "money categories are kept in parts but never add to attendance" do
    cats = [
      %{cm_id: 1, metric: :suma, format: "number"},
      %{cm_id: 5, metric: nil, format: "currency"}
    ]

    recs = [rec(10, 1, ~D[2026-11-12], 30), rec(10, 5, ~D[2026-11-12], 900)]

    assert %{10 => [%{asistencia: 30, parts: %{1 => 30, 5 => 900}} = w]} =
             Metrics.weekly(recs, cats, @tz)

    assert Metrics.value(w, 5) == 900
  end

  test "a week with only money is not captured: no zero attendance, no reporting campus" do
    cats = [
      %{cm_id: 1, metric: :suma, format: "number"},
      %{cm_id: 5, metric: nil, format: "currency"}
    ]

    recs = [
      rec(10, 1, ~D[2026-11-12], 30),
      rec(10, 1, ~D[2026-11-05], 25),
      rec(11, 5, ~D[2026-11-12], 900),
      # Campus 10 also has a money-only week: it is not a week of attendance.
      rec(10, 5, ~D[2026-11-19], 500)
    ]

    weeks = Metrics.weekly(recs, cats, @tz)
    assert [%{captured: false}, %{captured: true}, %{captured: true}] = weeks[10]
    assert %{captured: false, parts: %{5 => 900}} = hd(weeks[11])

    net = Metrics.network(weeks, ~D[2026-11-09])
    assert net.captured == [10]
    assert net.totals.asistencia == 30
    assert net.previous_total == 25
    assert Metrics.network(weeks, ~D[2026-11-16]).captured == []
  end

  test "only what the admin marked counts; money never does" do
    assert Metrics.bucket(%{metric: :suma}) == :suma
    assert Metrics.bucket(%{metric: :total}) == :total
    assert Metrics.bucket(%{metric: :none}) == nil
    assert Metrics.bucket(%{metric: nil}) == nil
    assert Metrics.bucket(%{format: "currency", metric: :suma}) == nil
  end

  test "a category marked total is the attendance; the others stay as parts" do
    cats = [
      %{cm_id: 1, name: "Attendance", metric: :total},
      %{cm_id: 2, name: "Líderes", metric: :suma}
    ]

    recs = [rec(10, 1, ~D[2026-11-12], 30), rec(10, 2, ~D[2026-11-12], 5)]

    assert %{10 => [%{asistencia: 30, parts: %{1 => 30, 2 => 5}} = w]} =
             Metrics.weekly(recs, cats, @tz)

    assert Metrics.value(w, :asistencia) == 30
    assert Metrics.value(w, 2) == 5
    assert Metrics.value(w, 99) == 0
  end

  test "a steadily growing campus is strong; a sustained decline deteriorates" do
    assert %{health: :strong} = Metrics.campus(weeks(Enum.to_list(10..22//1)))

    assert %{health: :deteriorating, trend: %{label: :down}} =
             Metrics.campus(weeks(Enum.to_list(30..18//-1)))
  end

  test "too little history has no health and a gap makes data incomplete" do
    assert %{health: :no_history} = Metrics.campus(weeks([10, 11, 12]))
    assert %{health: :no_data} = Metrics.campus([])

    gapped =
      weeks(Enum.to_list(10..20)) |> List.update_at(2, &%{&1 | monday: Date.add(&1.monday, 20)})

    assert %{health: h} = Metrics.campus(gapped)
    assert h in [:incomplete, :no_history]
  end

  test "weekly change is a strong signal only above 20% and 3 people" do
    assert %{change: %{strong?: true, diff: 4}} = Metrics.campus(weeks([10, 14]))
    assert %{change: %{strong?: false}} = Metrics.campus(weeks([4, 6]))
    assert %{change: %{strong?: false}} = Metrics.campus(weeks([20, 22]))
  end

  test "network totals only the chosen week" do
    wk = %{10 => weeks([10, 20]), 11 => weeks([5, 6])}
    wk = Map.update!(wk, 11, fn [w | rest] -> [%{w | monday: ~D[2026-11-09]} | rest] end)
    net = Metrics.network(wk, ~D[2026-11-16])
    assert net.totals.asistencia == 20
    assert net.captured == [10]
    assert net.previous_total == 16
  end

  test "the network trend always sums the campuses captured in the last week" do
    # 10 reported all three weeks; 11 skipped the middle one; 12 reported only before the last week.
    wk = %{
      10 => weeks([10, 20, 30]),
      11 => weeks([1, 2, 3]) |> List.delete_at(1),
      12 => weeks([99, 99, 99]) |> tl()
    }

    trend = Metrics.network_trend(wk, ~D[2026-11-16], 3)

    assert trend.campuses == 2
    assert Enum.map(trend.weeks, &{&1.total, &1.covered}) == [{11, 2}, {20, 1}, {33, 2}]
    assert Enum.map(trend.weeks, & &1.monday) == [~D[2026-11-02], ~D[2026-11-09], ~D[2026-11-16]]
  end

  describe "independent categories (metric :none or nil)" do
    @indep [
      %{cm_id: 1, metric: :suma, format: "number"},
      %{cm_id: 2, metric: :none, format: "number"},
      %{cm_id: 3, metric: nil, format: "number"},
      %{cm_id: 5, metric: nil, format: "currency"}
    ]

    test "a positive value and an explicit zero are kept without touching attendance" do
      recs = [
        rec(10, 1, ~D[2026-11-12], 30),
        rec(10, 2, ~D[2026-11-12], 4),
        rec(10, 3, ~D[2026-11-12], 0)
      ]

      assert %{10 => [%{asistencia: 30, captured: true, parts: %{1 => 30, 2 => 4, 3 => 0}} = w]} =
               Metrics.weekly(recs, @indep, @tz)

      assert Metrics.value(w, 2) == 4
      assert Metrics.value(w, 3) == 0
    end

    test "a week with only independent categories is not captured" do
      recs = [rec(10, 1, ~D[2026-11-05], 25), rec(10, 2, ~D[2026-11-12], 4)]
      weeks = Metrics.weekly(recs, @indep, @tz)

      assert [%{captured: false, asistencia: 0, parts: %{2 => 4}}, %{captured: true}] = weeks[10]
      assert Metrics.network(weeks, ~D[2026-11-09]).captured == []
      assert %{weeks: 1, current: 25} = Metrics.campus(weeks[10])
    end

    test "an explicit total still overrides components while independent ones stay out of it" do
      cats = [
        %{cm_id: 1, metric: :total, format: "number"},
        %{cm_id: 2, metric: :suma, format: "number"},
        %{cm_id: 3, metric: :none, format: "number"}
      ]

      recs = [
        rec(10, 1, ~D[2026-11-12], 50),
        rec(10, 2, ~D[2026-11-12], 5),
        rec(10, 3, ~D[2026-11-12], 9)
      ]

      assert %{10 => [%{asistencia: 50, parts: %{1 => 50, 2 => 5, 3 => 9}}]} =
               Metrics.weekly(recs, cats, @tz)
    end

    test "money never counts, with or without attendance in the week" do
      recs = [
        rec(10, 5, ~D[2026-11-12], 900),
        rec(11, 1, ~D[2026-11-12], 10),
        rec(11, 5, ~D[2026-11-12], 50)
      ]

      weeks = Metrics.weekly(recs, @indep, @tz)

      assert [%{asistencia: 0, captured: false, parts: %{5 => 900}}] = weeks[10]
      assert [%{asistencia: 10, captured: true, parts: %{1 => 10, 5 => 50}}] = weeks[11]
    end
  end

  describe "nullable access and like-for-like comparison" do
    defp wk(monday, asistencia, parts \\ %{}, captured \\ true),
      do: %{monday: monday, asistencia: asistencia, parts: parts, captured: captured}

    @m ~D[2026-11-16]
    @p ~D[2026-11-09]

    test "recorded/2 tells a recorded zero from an absent value" do
      w = wk(@m, 0, %{7 => 0})
      assert Metrics.recorded(w, :asistencia) == 0
      assert Metrics.recorded(w, 7) == 0
      assert Metrics.recorded(w, 8) == nil
      assert Metrics.recorded(nil, 7) == nil
      # A week with only independent or money parts has no attendance record.
      assert Metrics.recorded(wk(@m, 0, %{5 => 900}, false), :asistencia) == nil
      assert Metrics.recorded(wk(@m, 0, %{5 => 900}, false), 5) == 900
    end

    test "the comparison only uses campuses with a record in both weeks" do
      weeks = %{
        1 => [wk(@m, 15), wk(@p, 12)],
        2 => [wk(@p, 8)],
        3 => [wk(@m, 40)]
      }

      assert Metrics.comparison(weeks, @m) ==
               %{campuses: 1, current: 15, previous: 12, diff: 3, pct: 25.0}

      # Recorded totals are not the comparison: 15 now vs 20 before is not a 25% drop.
      assert Metrics.network(weeks, @m).previous_total == 20
    end

    test "no comparable cohort means no comparison; a zero base means no percentage" do
      assert Metrics.comparison(%{}, @m) == nil
      assert Metrics.comparison(%{1 => [wk(@m, 5)], 2 => [wk(@p, 5)]}, @m) == nil

      assert %{campuses: 1, diff: 5, pct: nil} =
               Metrics.comparison(%{1 => [wk(@m, 5), wk(@p, 0)]}, @m)
    end

    test "a category compares only campuses that recorded it, independently of attendance" do
      weeks = %{
        1 => [wk(@m, 10, %{9 => 3}), wk(@p, 10, %{9 => 0})],
        2 => [wk(@m, 10, %{}), wk(@p, 10, %{9 => 4})]
      }

      assert %{campuses: 1, current: 3, previous: 0, pct: nil} = Metrics.comparison(weeks, @m, 9)
      assert %{campuses: 2, current: 20, previous: 20, pct: pct} = Metrics.comparison(weeks, @m)
      assert pct == 0.0
    end

    test "recency separates the requested week from the last recorded one" do
      m = weeks([10, 11, 12, 13]) |> Metrics.campus()
      assert %{recorded_this_week: true, weeks_since_record: 0} = Metrics.recency(m, @m)

      assert %{recorded_this_week: false, weeks_since_record: 3} =
               Metrics.recency(m, Date.add(@m, 21))

      assert %{recorded_this_week: false, weeks_since_record: nil} =
               Metrics.recency(Metrics.campus([]), @m)
    end
  end
end
