defmodule ReportesCm.Demo.StoriesTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Demo.{Stories, Zones}

  @weeks 0..13

  defp group(n), do: Enum.at(Zones.groups(), n - 1)
  defp texts(g, ws \\ @weeks), do: for(w <- ws, t <- Stories.notes(g, w), do: {w, t})
  defp all, do: for(g <- Zones.groups(), {w, t} <- texts(g), do: {g, w, t})

  test "the ghost group goes silent: no reports in its last three weeks" do
    g = group(19)
    for w <- 11..13, do: assert(Stories.notes(g, w) == [])
    assert Enum.any?(Stories.notes(g, 10), &(&1 =~ ~r/skip/i))
  end

  test "newborn group has no reports before it exists" do
    g = group(24)
    for w <- 0..8, do: assert(Stories.notes(g, w) == [])
    assert Stories.notes(g, 9) != []
  end

  test "no phone numbers or emails; every text fits Church Metrics' 500 chars" do
    for {_, _, t} <- all() do
      refute t =~ ~r/\d{3}[-\s]?\d{3}[-\s]?\d{4}|@/
      assert String.length(t) <= 500
    end
  end

  test "about 550 reports across the demo" do
    total = length(all())
    assert total >= 450 and total <= 650
  end

  test "zone stories line up with the numbers" do
    bay = for g <- Zones.groups(), g.zone == "Bay Ridge", {w, t} <- texts(g, 9..13), do: {w, t}
    assert Enum.any?(bay, fn {_, t} -> t =~ ~r/tired|work|exhausted/i end)

    astoria = for g <- Zones.groups(), g.zone == "Astoria", {_, t} <- texts(g, 8..13), do: t
    assert Enum.any?(astoria, &(&1 =~ ~r/new|split|space/i))

    assert group(15) |> texts() |> Enum.any?(fn {_, t} -> t =~ ~r/pace|tired|burn/i end)
  end

  test "growing groups explain their growth with concrete practices" do
    astoria = for g <- Zones.groups(), g.zone == "Astoria", {_, t} <- texts(g), do: t

    for re <- [~r/dinner|eating/i, ~r/greeter/i, ~r/invite/i, ~r/lead/i] do
      assert Enum.any?(astoria, &(&1 =~ re)), "missing #{inspect(re)}"
    end
  end

  test "two groups of the same profile never share a practice text, but share some practices" do
    practice = ~r/invite|asked|dinner|greeter|lead|coach|kitchen|offering/i

    shared = fn x, y ->
      for {_, t} <- texts(group(x)), {_, ^t} <- texts(group(y)), t =~ practice, do: t
    end

    assert shared.(3, 23) == []
    assert shared.(29, 35) == []

    for n <- [3, 23],
        do: assert(Enum.any?(texts(group(n)), fn {_, t} -> t =~ ~r/invite|asked/i end))
  end

  test "a bilingual group writes in Spanish" do
    corona = for g <- Zones.groups(), g.zone == "Corona", {_, t} <- texts(g), do: t
    assert Enum.any?(corona, &(&1 =~ ~r/gracias|hermanos|oraci/i))
  end

  test "a story follows the same person across at least three weeks" do
    names =
      ~w(James Maria David Sarah Michael Jessica Daniel Ashley Chris Priya Marcus Elena Tyler Grace Kevin Naomi Andre Hannah Luis Rachel)

    assert Enum.any?(Zones.groups(), fn g ->
             ts = texts(g)

             Enum.any?(names, fn name ->
               ts
               |> Enum.filter(fn {_, t} -> t =~ name end)
               |> Enum.map(&elem(&1, 0))
               |> Enum.uniq()
               |> length() >= 3
             end)
           end)
  end

  test "deterministic" do
    assert texts(group(7)) == texts(group(7))
  end
end
