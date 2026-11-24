defmodule ReportesCm.StorageTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Storage

  test "stores and reads a file" do
    key = "t/#{System.unique_integer([:positive])}.jpg"
    assert :ok = Storage.put(key, "datos")
    assert {:ok, "datos"} = Storage.get(key)
  end

  test "rejects keys that escape the directory" do
    assert {:error, :invalid_key} = Storage.put("../fuera.jpg", "x")
    assert {:error, :invalid_key} = Storage.get("/etc/passwd")
  end
end
