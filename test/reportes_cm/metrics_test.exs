defmodule ReportesCm.MetricsTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Metrics

  @tz "America/Bogota"
  @cats [
    %{cm_id: 1, name: "Líderes", metric: :suma, supervision: false},
    %{cm_id: 2, name: "Supervisores", metric: :suma, supervision: true},
    %{cm_id: 3, name: "Invitados", metric: :suma, supervision: false},
    %{cm_id: 9, name: "Otra cosa", metric: :none, supervision: false}
  ]

  defp rec(campus, cat, day, value, hour \\ 15),
    do: %{
      campus_cm_id: campus,
      category_cm_id: cat,
      service_at: DateTime.new!(day, Time.new!(hour, 0, 0), "Etc/UTC"),
      value: value
    }

  # n weeks of attendance ending on Monday 2026-11-16, most recent first.
  defp weeks(values, sup \\ 1) do
    values
    |> Enum.reverse()
    |> Enum.with_index()
    |> Enum.map(fn {v, i} ->
      %{
        monday: Date.add(~D[2026-11-16], -7 * i),
        asistencia: v,
        supervision: sup,
        parts: %{},
        captured: true
      }
    end)
  end

  test "weekly buckets by local Monday; attendance sums the categories marked suma and unknown categories are ignored" do
    records = [
      # Sunday 20:00 Bogotá = Monday 01:00 UTC: still in the week that ends
      rec(10, 1, ~D[2026-11-23], 20, 1),
      rec(10, 2, ~D[2026-11-23], 2, 1),
      rec(10, 1, ~D[2026-11-12], 10),
      rec(10, 3, ~D[2026-11-12], 4),
      # category that is not attendance: creates no week
      rec(10, 9, ~D[2026-11-05], 4)
    ]

    assert %{10 => [a, b]} = Metrics.weekly(records, @cats, @tz)

    assert %{monday: ~D[2026-11-16], asistencia: 22, supervision: 2, parts: %{1 => 20, 2 => 2}} =
             a

    assert %{monday: ~D[2026-11-09], asistencia: 14, parts: %{3 => 4}} = b
  end

  test "money categories are kept in parts but never add to attendance" do
    cats = [
      %{cm_id: 1, metric: :suma, supervision: false, format: "number"},
      %{cm_id: 5, metric: nil, supervision: false, format: "currency"}
    ]

    recs = [rec(10, 1, ~D[2026-11-12], 30), rec(10, 5, ~D[2026-11-12], 900)]

    assert %{10 => [%{asistencia: 30, parts: %{1 => 30, 5 => 900}} = w]} =
             Metrics.weekly(recs, cats, @tz)

    assert Metrics.value(w, 5) == 900
  end

  test "a week with only money is not captured: no zero attendance, no reporting campus" do
    cats = [
      %{cm_id: 1, metric: :suma, supervision: false, format: "number"},
      %{cm_id: 5, metric: nil, supervision: false, format: "currency"}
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
      %{cm_id: 1, name: "Attendance", metric: :total, supervision: false},
      %{cm_id: 2, name: "Líderes", metric: :suma, supervision: false}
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

  test "supervision is consistent when most weeks have supervisors" do
    assert %{supervision: %{status: :consistent}} = Metrics.campus(weeks(Enum.to_list(1..8), 2))
    assert %{supervision: %{status: :low}} = Metrics.campus(weeks(Enum.to_list(1..8), 0))
    assert %{supervision: %{status: :short}} = Metrics.campus(weeks([1, 2, 3]))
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
end
