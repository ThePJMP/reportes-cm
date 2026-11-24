defmodule ReportesCm.StorageTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Storage

  test "guarda y lee un archivo" do
    key = "t/#{System.unique_integer([:positive])}.jpg"
    assert :ok = Storage.put(key, "datos")
    assert {:ok, "datos"} = Storage.get(key)
  end

  test "rechaza llaves que se salen del directorio" do
    assert {:error, :invalid_key} = Storage.put("../fuera.jpg", "x")
    assert {:error, :invalid_key} = Storage.get("/etc/passwd")
  end
end
