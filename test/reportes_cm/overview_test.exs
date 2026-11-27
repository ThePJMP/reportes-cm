defmodule ReportesCm.OverviewTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Overview

  @monday ~D[2026-11-16]

  defp campus(name, current, diff, health, extra \\ %{}) do
    change = if diff, do: %{diff: diff, pct: 10.0, strong?: abs(diff) >= 3}

    Map.merge(
      %{name: name, current: current, change: change, health: health, monday: @monday},
      extra
    )
  end

  defp net(campuses, comparison \\ nil),
    do: %{
      campuses: campuses,
      monday: @monday,
      totals: %{asistencia: 999},
      comparison: comparison
    }

  test "the headline reports the like-for-like comparison it is given, not its own arithmetic" do
    campuses = [campus("A", 110, 10, :stable), campus("C", 50, nil, :no_history)]
    cmp = %{campuses: 1, current: 110, previous: 100, diff: 10, pct: 10.0}

    %{headline: h} = Overview.build(net(campuses, cmp), ["D"])
    assert h.total == 999
    assert %{compared: 1, reported: 2, missing: 1, delta: 10, delta_pct: 10.0} = h
  end

  test "without a comparable cohort there is no comparison" do
    %{headline: h} = Overview.build(net([campus("C", 50, nil, :no_history)]), [])
    assert %{compared: 0, delta: 0, delta_pct: nil} = h
  end

  test "campuses that did not report this week are ignored" do
    old = campus("Old", 40, 5, :strong, %{monday: Date.add(@monday, -14)})
    %{headline: h, celebrate: c} = Overview.build(net([old]), [])
    assert h.reported == 0
    assert c == []
    assert h.delta_pct == nil
  end

  test "celebrate: growth that clears the noise threshold, biggest gain first, max 3" do
    campuses =
      for {n, d} <- [{"a", 4}, {"b", 20}, {"c", 9}, {"d", 12}, {"e", 1}],
          do: campus(n, 100, d, :improving)

    %{celebrate: c} = Overview.build(net(campuses), [])
    assert Enum.map(c, & &1.name) == ["b", "d", "c"]
  end

  test "accompany: falling campuses, the furthest below their average first, max 5" do
    campuses =
      for {n, avg} <- Enum.with_index(~w(a b c d e f g), fn n, i -> {n, -5.0 * (i + 1)} end),
          do: campus(n, 10, -2, :watch, %{avg_diff_pct: avg})

    stable = campus("ok", 10, 0, :stable, %{avg_diff_pct: -50.0})

    %{accompany: a} = Overview.build(net([stable | campuses]), [])
    assert Enum.map(a, & &1.name) == ~w(g f e d c)
  end

  test "campuses without history are counted apart, not as stable" do
    campuses = [campus("n", 5, nil, :no_history), campus("i", 5, nil, :incomplete)]
    assert %{few_data: 2, accompany: [], celebrate: []} = Overview.build(net(campuses), [])
  end

  test "cut lists keep the size of what matched, and few_data names are bounded and sorted" do
    ups = for n <- 1..5, do: campus("u#{n}", 100, n + 3, :strong)
    downs = for n <- 1..8, do: campus("d#{n}", 10, -1, :watch, %{avg_diff_pct: -1.0 * n})
    few = for n <- 12..1//-1, do: campus("f#{n}", 5, nil, :no_history)

    ov = Overview.build(net(ups ++ downs ++ few), [])
    assert {length(ov.celebrate), ov.celebrate_total} == {3, 5}
    assert {length(ov.accompany), ov.accompany_total} == {5, 8}
    assert ov.few_data == 12
    assert length(ov.few_data_campuses) == 10

    assert Enum.map(ov.few_data_campuses, & &1.name) ==
             Enum.sort(Enum.map(ov.few_data_campuses, & &1.name))
  end
end
