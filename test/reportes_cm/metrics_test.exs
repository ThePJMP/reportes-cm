defmodule ReportesCm.MetricsTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Metrics

  @tz "America/Bogota"
  @cats [
    %{cm_id: 1, name: "Líderes"},
    %{cm_id: 2, name: "Supervisores"},
    %{cm_id: 3, name: "Invitados"},
    %{cm_id: 9, name: "Otra cosa"}
  ]

  defp rec(campus, cat, day, value, hour \\ 15),
    do: %{
      campus_cm_id: campus,
      category_cm_id: cat,
      service_at: DateTime.new!(day, Time.new!(hour, 0, 0), "Etc/UTC"),
      value: value
    }

  # n semanas de asistencia terminando en el lunes 2026-11-16, la más reciente primero.
  defp weeks(values, sup \\ 1) do
    values
    |> Enum.reverse()
    |> Enum.with_index()
    |> Enum.map(fn {v, i} ->
      %{
        monday: Date.add(~D[2026-11-16], -7 * i),
        asistencia: v,
        supervisores: sup,
        invitados: 0,
        lideres: 0,
        jovenes: 0,
        captured: true
      }
    end)
  end

  test "weekly buckets by local Monday; attendance is S+L+J+I and unknown categories are ignored" do
    records = [
      # domingo 20:00 Bogotá = lunes 01:00 UTC: sigue en la semana que termina
      rec(10, 1, ~D[2026-11-23], 20, 1),
      rec(10, 2, ~D[2026-11-23], 2, 1),
      rec(10, 1, ~D[2026-11-12], 10),
      rec(10, 3, ~D[2026-11-12], 4),
      # categoría que no es de asistencia: no crea semana
      rec(10, 9, ~D[2026-11-05], 4)
    ]

    assert %{10 => [a, b]} = Metrics.weekly(records, @cats, @tz)
    assert %{monday: ~D[2026-11-16], asistencia: 22, supervisores: 2} = a
    assert %{monday: ~D[2026-11-09], asistencia: 14, invitados: 4} = b
  end

  test "the admin's choice beats the name; money never counts" do
    assert Metrics.bucket(%{name: "Attendance", metric: :jovenes}) == :jovenes
    assert Metrics.bucket(%{name: "Líderes", metric: :none}) == nil
    assert Metrics.bucket(%{name: "Líderes", metric: nil}) == :lideres
    assert Metrics.bucket(%{name: "Invitados", format: "currency", metric: :invitados}) == nil
    assert Metrics.bucket(%{name: "Attendance"}) == nil
  end

  test "a category marked total is the attendance, not a role" do
    cats = [%{cm_id: 1, name: "Attendance", metric: :total}, %{cm_id: 2, name: "Líderes"}]
    recs = [rec(10, 1, ~D[2026-11-12], 30), rec(10, 2, ~D[2026-11-12], 5)]

    assert %{10 => [%{asistencia: 30, lideres: 5}]} = Metrics.weekly(recs, cats, @tz)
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
end
