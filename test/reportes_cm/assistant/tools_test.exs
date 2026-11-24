defmodule ReportesCm.Assistant.ToolsTest do
  use ExUnit.Case, async: true

  @names ~w(network_status campus_health weekly_series recent_reports declining_campuses missing_reports)

  test "el dominio expone exactamente las seis herramientas de lectura" do
    exposed =
      ReportesCm.Assistant
      |> AshAi.Info.tools()
      |> Enum.map(&to_string(&1.name))
      |> Enum.sort()

    assert exposed == Enum.sort(@names)
  end
end
