defmodule ReportesCm.Reports.ReplyLanguageTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Reports.{Lang, Reply}

  test "leader-facing texts follow the organization's language" do
    assert Lang.run(%{language: "en"}, fn -> Reply.limit(:too_long) end) =~ "too long"
    assert Lang.run(%{language: "es"}, fn -> Reply.limit(:too_long) end) =~ "muy largo"
  end

  test "the confirmation prompt asks for yes in English and sí in Spanish" do
    s = [%{"campus" => "A", "category" => "Adults", "value" => 900, "usual" => 90}]
    assert Lang.run(%{language: "en"}, fn -> Reply.confirm(s) end) =~ "*yes*"
    assert Lang.run(%{language: "es"}, fn -> Reply.confirm(s) end) =~ "*sí*"
  end
end
