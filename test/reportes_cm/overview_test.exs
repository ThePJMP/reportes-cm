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

  defp net(campuses), do: %{campuses: campuses, monday: @monday, totals: %{asistencia: 999}}

  test "the comparison only counts campuses with a previous week" do
    campuses = [
      campus("A", 110, 10, :stable),
      campus("B", 90, -10, :stable),
      # No previous week: in the total, out of the comparison.
      campus("C", 50, nil, :no_history)
    ]

    %{headline: h} = Overview.build(net(campuses), ["D"])
    assert h.total == 999
    assert h.compared == 2
    assert h.reported == 3
    assert h.missing == 1
    # A: 100 → 110, B: 100 → 90: 200 → 200.
    assert h.delta == 0
    assert h.delta_pct == 0.0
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
end
