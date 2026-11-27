defmodule ReportesCm.Assistant.ToolsTest do
  use ExUnit.Case, async: true

  @names ~w(network_overview network_trend network_status campus_health weekly_series recent_reports declining_campuses missing_reports categories)

  test "the domain exposes exactly the nine read tools" do
    exposed =
      ReportesCm.Assistant
      |> AshAi.Info.tools()
      |> Enum.map(&to_string(&1.name))
      |> Enum.sort()

    assert exposed == Enum.sort(@names)
  end
end
