defmodule ReportesCm.Demo.ZonesTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Demo.Zones

  setup do
    {:ok, groups: Zones.groups()}
  end

  test "40 groups: 20 zones, two each, one per zone in the first 20", %{groups: groups} do
    assert length(groups) == 40
    assert groups |> Enum.map(& &1.zone) |> Enum.uniq() |> length() == 20
    assert groups |> Enum.frequencies_by(& &1.zone) |> Map.values() |> Enum.uniq() == [2]
    assert groups |> Enum.take(20) |> Enum.map(& &1.zone) |> Enum.uniq() |> length() == 20
    assert groups |> Enum.map(& &1.name) |> Enum.uniq() |> length() == 40
  end

  test "naming and aliases", %{groups: groups} do
    g = Enum.find(groups, &(&1.n == 3))
    assert %{name: "SG 003 Astoria", code: "003", aliases: ["SG 003", "SG 3"]} = g
  end

  test "coordinates are inside New York City", %{groups: groups} do
    assert Enum.all?(
             groups,
             &(&1.lat >= 40.55 and &1.lat <= 40.92 and &1.lon >= -74.26 and &1.lon <= -73.70)
           )

    by_borough = Enum.frequencies_by(Enum.take(groups, 20), & &1.borough)
    assert by_borough["Brooklyn"] >= 2 and by_borough["Queens"] >= 2 and by_borough["Bronx"] >= 2
    assert by_borough["Staten Island"] >= 1 and by_borough["Manhattan"] >= 2
  end

  test "zone personalities", %{groups: groups} do
    profile = fn zone -> for g <- groups, g.zone == zone, do: g.profile end

    assert profile.("Astoria") == [:growing, :growing]
    assert profile.("Bay Ridge") == [:declining, :declining]
    assert profile.("Flushing") == [:closed, :closed]
    assert :burnout in profile.("Harlem")
    assert Enum.find(groups, &(&1.n == 19)).profile == :ghost

    profiles = groups |> Enum.map(& &1.profile) |> MapSet.new()

    for p <- ~w(growing declining closed burnout ghost spike newborn steady strong)a,
        do: assert(p in profiles)
  end

  test "host details", %{groups: groups} do
    assert Enum.all?(groups, &(&1.host_phone =~ ~r/^917\d{7}$/ and &1.address =~ "New York, NY"))
  end
end
