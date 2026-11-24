defmodule ReportesCm.DemoTest do
  use ReportesCm.DataCase, async: false

  import ReportesCm.SetupFixtures

  alias ReportesCm.Reports.{Mapping, Parser}
  alias ReportesCm.Setup.{Campus, Category}

  test "seeds 100 Cancún groups, once, and the parser finds them by code" do
    org = organization!()

    assert %{groups: 100, categories_and_roles: true} = ReportesCm.Demo.seed!(org)
    assert %{categories_and_roles: false} = ReportesCm.Demo.seed!(org)

    campuses = Ash.read!(Campus, authorize?: false)
    assert length(campuses) == 100

    assert Enum.all?(
             campuses,
             &(&1.city == "Cancún" and &1.latitude > 21.0 and &1.longitude < -86.7)
           )

    assert length(Ash.read!(Category, authorize?: false)) == 4

    mapping = Mapping.load(org)

    assert {:ok, %{"groups" => [%{"group" => "GP 042", "roles" => %{"lider" => 2}}]}} =
             Parser.parse("Reporte GP 042\n2 líderes\n5 jóvenes", mapping)

    assert {:ok, %{"groups" => [%{"group" => "GP 7"}]}} =
             Parser.parse("GP 7\n1 líder\n3 jóvenes", mapping)
  end
end
