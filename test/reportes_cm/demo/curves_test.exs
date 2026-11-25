defmodule ReportesCm.Demo.CurvesTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Demo.{Curves, Zones}

  @weeks 14

  defp series(group, key), do: for(w <- 0..(@weeks - 1), do: Curves.value(group, key, w, @weeks))
  defp group(n), do: Enum.at(Zones.groups(), n - 1)
  defp of_profile(p), do: Enum.filter(Zones.groups(), &(&1.profile == p))

  test "names of the seven categories" do
    assert Curves.keys() |> Enum.map(&Curves.category_name/1) == [
             "Attendance",
             "Attendance - Kids",
             "First-Time Guests",
             "Salvations",
             "Rededications",
             "Contributions",
             "Emerging Leaders"
           ]
  end

  test ":steady groups stay in a believable range" do
    for g <- of_profile(:steady) do
      assert Enum.all?(series(g, :attendance), &(&1 in 8..17)), "#{g.name} attendance"
      assert Enum.all?(series(g, :kids), &(&1 in 1..6)), "#{g.name} kids"

      for {att, money} <- Enum.zip(series(g, :attendance), series(g, :contributions)),
          money > 0 do
        assert money >= 8 * att and money <= 26 * att
      end
    end
  end

  test ":growing grows and welcomes guests" do
    for g <- of_profile(:growing) do
      att = series(g, :attendance)
      assert List.last(att) - hd(att) >= 5
      assert Enum.sum(series(g, :guests)) >= 12
    end
  end

  test ":declining falls and has no guests" do
    for g <- of_profile(:declining) do
      att = series(g, :attendance)
      assert Enum.at(att, 9) - List.last(att) >= 4
      assert Enum.all?(series(g, :guests), &(&1 == 0))
    end
  end

  test ":closed is stable with no guests" do
    for g <- of_profile(:closed) do
      att = series(g, :attendance)
      assert Enum.max(att) - Enum.min(att) <= 3
      assert Enum.all?(series(g, :guests), &(&1 == 0))
    end
  end

  test ":burnout is big with no emerging leaders; :strong gives generously" do
    [b] = of_profile(:burnout)
    assert Enum.all?(series(b, :attendance), &(&1 >= 18))
    assert Enum.all?(series(b, :leaders), &(&1 == 0))

    for g <- of_profile(:strong) do
      assert Enum.all?(series(g, :attendance), &(&1 >= 16))
      assert Enum.count(series(g, :contributions), &(&1 >= 400)) >= 10
    end
  end

  test ":ghost goes silent for the last three weeks (nil, never zero)" do
    [g] = of_profile(:ghost)

    for key <- Curves.keys() do
      s = series(g, key)
      assert Enum.take(s, -3) == [nil, nil, nil]
      assert Enum.all?(Enum.take(s, 11), &is_integer/1)
    end
  end

  test ":newborn starts reporting in week 9 and grows" do
    [g] = of_profile(:newborn)
    att = series(g, :attendance)
    assert Enum.take(att, 9) == List.duplicate(nil, 9)
    assert hd(Enum.drop(att, 9)) <= 7
    assert List.last(att) >= 8
  end

  test ":spike has one 2.5x week with salvations" do
    [g] = of_profile(:spike)
    att = series(g, :attendance)
    median = att |> Enum.sort() |> Enum.at(div(@weeks, 2))
    spikes = Enum.with_index(att) |> Enum.filter(fn {a, _} -> a >= 2.5 * median end)
    assert [{_, w}] = spikes
    assert Curves.value(g, :salvations, w, @weeks) >= 2
  end

  test "rare events stay rare across the network" do
    groups = Zones.groups()

    per_week =
      for w <- 0..(@weeks - 1) do
        groups |> Enum.map(&(Curves.value(&1, :salvations, w, @weeks) || 0)) |> Enum.sum()
      end

    avg = Enum.sum(per_week) / @weeks
    assert avg >= 3 and avg <= 9

    reded = for g <- groups, v <- series(g, :rededications), do: v || 0
    assert Enum.sum(reded) <= 25
  end

  test "deterministic, and late summer is quieter than September" do
    assert series(group(5), :attendance) == series(group(5), :attendance)
    steady = of_profile(:steady)

    mean = fn ws ->
      for(g <- steady, w <- ws, do: Curves.value(g, :attendance, w, @weeks))
      |> then(&(Enum.sum(&1) / length(&1)))
    end

    assert mean.(3..5) >= mean.(0..1) * 1.03
  end
end
