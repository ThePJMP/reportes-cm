defmodule ReportesCmWeb.TimeZonesTest do
  use ExUnit.Case, async: true

  test "every listed zone is known to the app's time zone database" do
    for zone <- ReportesCmWeb.TimeZones.all() do
      assert {:ok, _} = DateTime.now(zone), "zona desconocida: #{zone}"
    end
  end

  test "keeps a current value that is not in the list" do
    assert [{"Current", [{"Asia/Tokyo", "Asia/Tokyo"}]} | _] =
             ReportesCmWeb.TimeZones.options("Asia/Tokyo")
  end
end
