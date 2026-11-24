defmodule ReportesCm.Reports.ParserTest do
  use ExUnit.Case, async: true

  alias ReportesCm.Reports.{Mapping, Parser}

  @mapping %Mapping{
    timezone: "America/Cancun",
    campuses: [
      %{cm_id: 1, name: "SG 518", aliases: []},
      %{cm_id: 2, name: "SG 221", aliases: []},
      %{cm_id: 3, name: "SG 22", aliases: []}
    ],
    roles: [
      %{key: "lider", label: "Líder", synonyms: ["líderes", "lideres"], category_cm_id: 10},
      %{key: "joven", label: "Joven", synonyms: ["jóvenes", "jovenes"], category_cm_id: 11},
      %{key: "invitado", label: "Invitado", synonyms: ["invitados"], category_cm_id: 12},
      %{key: "supervisor", label: "Supervisor", synonyms: ["supervisora"], category_cm_id: 13}
    ]
  }

  defp group(text) do
    assert {:ok, %{"source" => "parser", "groups" => [g]}} = Parser.parse(text, @mapping)
    g
  end

  test "plantilla simple" do
    g = group("Reporte de Asistencia SG 518\n\n2 líderes\n5 jóvenes\n1 invitado")
    assert g["group"] == "SG 518"
    assert g["roles"] == %{"lider" => 2, "joven" => 5, "invitado" => 1}
    assert g["total"] == nil
  end

  test "greeting, attached campus, parentheses and total" do
    g =
      group(
        "Buenas noches.\n\nReporte de asistencia de SG221 \n\n2 líderes \n1 supervisora \n10 jóvenes\n1 invitado (amigo de Marco)\n\nTotal 14 jóvenes"
      )

    assert g["group"] == "SG221"
    assert g["roles"] == %{"lider" => 2, "supervisor" => 1, "joven" => 10, "invitado" => 1}
    assert g["total"] == 14
  end

  test "\"Role: n\" format and no campus" do
    g = group("Líderes: 2\nJóvenes - 4")
    assert g["group"] == nil
    assert g["roles"] == %{"lider" => 2, "joven" => 4}
  end

  test "real messages: inline greeting, bullets and \"N en total\"" do
    g = group("Buenas noches SG 221\n● 2 líderes\n● 2 jóvenes\n\n■ Total: 4 personas")
    assert g["group"] == "SG 221" and g["total"] == 4

    g = group("Reporte de Asistencia SG 518\n\n2 líderes\n6 jóvenes\n3 invitados\n\n11 en total")
    assert g["total"] == 11
  end

  test "a header with an unknown campus is not ignored" do
    assert Parser.parse("Buenas noches, reporte de HSG 232:\n1 líder", @mapping) == :fallback
  end

  test "campus SG 22 is not confused with SG 221" do
    assert group("SG 22\n1 líder")["group"] == "SG 22"
    assert group("SG 221\n1 líder")["group"] == "SG 221"
  end

  test "lines without figures are stored as a note, no AI" do
    assert {:ok, %{"groups" => [%{"notes" => "Hoy llovió mucho\nVino visita de otra iglesia"}]}} =
             Parser.parse(
               "SG 518\n2 líderes\nHoy llovió mucho\nVino visita de otra iglesia",
               @mapping
             )

    assert {:ok, %{"groups" => [%{"notes" => nil}]}} = Parser.parse("SG 518\n2 líderes", @mapping)
  end

  test "falls back to Claude on what it does not recognize" do
    for text <- [
          "SG 518\n2 líderes\n3 apoyos",
          "SG 518\nCJ 221\n2 líderes",
          "SG 518\n2 líderes\n3 líderes",
          "SG 518\ndos líderes",
          "Corrección: SG 518\n2 líderes",
          "SG 518\nNo hubo reunión",
          "Hola a todos"
        ] do
      assert Parser.parse(text, @mapping) == :fallback, text
    end
  end
end
