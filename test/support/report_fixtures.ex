defmodule ReportesCm.ReportFixtures do
  @moduledoc """
  Reportes de ejemplo inventados (formatos variados, sin datos reales) y la
  configuración de ejemplo de una red demo.

  Para cada reporte hay tres cosas:

    * `text` — el mensaje tal cual llegó al grupo (inventado).
    * `extraction` — lo que esperamos que Claude devuelva (conteos por **rol**,
      sin mapear). Los tests del resolver lo usan como si fuera la respuesta.
    * `expected` — lo que debe quedar en Church Metrics (por **categoría**).
  """

  alias ReportesCm.Reports.Mapping

  # Invented messages that mimic the formats leaders use (typos, emojis, totals).
  @texts [
    "Buenas noches.\n\nReporte de asistencia de SG 221\n\n2 líderes\n1 supervisora\n10 jóvenes\n1 invitado\n\nTotal 14 jóvenes",
    "Reporte de SG Oak\n1 supervisor\n1 lider\n1 sub lider\n1 apoyo\n4 jóvenes\nTotal: 8 personas",
    "Buenas noches\nReporte de SG. Maple\n\n1 líder\n1 pastora\n1 anfitriona\n4 invitandos\n\nTotal 7 personas\nY 1 🐕",
    "Buenas noches, comparto el Reporte de SG65 🏡\n\n2 liderer\n1 Apoyo\n5 jóvenes\n\nTotal 8 personas\n\n(Se nos olvidó tomar la foto)",
    "Reporte de Asistencia SG 518\n\n2 líderes\n6 jóvenes\n3 invitados\n\n11 en total",
    "Buenas noches, reporte de asistencia de Sg227;\n2 líderes\n2 jovenes\nTotal 4 personas",
    "Buenas noches SG 94\n2 líderes\n2 jóvenes\n\nTotal: 4 personas",
    "Buenas noches, reporte de HSG 232:\n\n● 1 líder\n● 1 sublíder\n● 8 jóvenes\n\n■ TOTAL 10 jóvenes"
  ]

  # The network's Church Metrics categories (made-up ids, stable in tests).
  @supervisores 101
  @lideres 102
  @jovenes 103
  @invitados 104

  def category_ids,
    do: %{
      supervisores: @supervisores,
      lideres: @lideres,
      jovenes: @jovenes,
      invitados: @invitados
    }

  @doc "The demo network's mapping as the admin would leave it in the app."
  def demo_mapping do
    %Mapping{
      timezone: "America/Cancun",
      categories: [
        %{cm_id: @supervisores, name: "Supervisores"},
        %{cm_id: @lideres, name: "Líderes"},
        %{cm_id: @jovenes, name: "Jóvenes"},
        %{cm_id: @invitados, name: "Invitados"}
      ],
      roles: [
        role("supervisor", "Supervisor", ["supervisora", "sup"], @supervisores),
        role("pastor", "Pastor", ["pastora"], @supervisores),
        role("lider", "Líder", ["lider", "líderes", "lideres"], @lideres),
        role("sublider", "Sublíder", ["sub líder", "sub-líder", "sublider"], @lideres),
        role("joven", "Joven", ["jóvenes", "jovenes", "chavos"], @jovenes),
        role("apoyo", "Apoyo", [], @jovenes),
        role("anfitrion", "Anfitrión", ["anfitriona"], @jovenes),
        role("invitado", "Invitado", ["invitada", "invitados", "visitas"], @invitados)
      ],
      campuses: [
        campus(221, "SG 221", ["SG221"]),
        campus(222, "SG Oak", ["Oak"]),
        campus(223, "SG Maple", ["Maple"]),
        campus(65, "SG 65", []),
        campus(518, "SG 518", []),
        campus(227, "SG 227", []),
        campus(94, "SG 94", []),
        campus(232, "HSG 232", [])
      ]
    }
  end

  defp role(key, label, synonyms, category_cm_id),
    do: %{key: key, label: label, synonyms: synonyms, category_cm_id: category_cm_id}

  defp campus(cm_id, name, aliases),
    do: %{
      cm_id: cm_id,
      name: name,
      aliases: aliases,
      service_time_cm_id: 9000 + cm_id,
      time_of_day: "20:00:00",
      cm_timezone: "Mexico City"
    }

  @doc "The 8 sample reports, in order."
  def reports do
    texts = @texts

    [
      {"SG 221", %{"supervisor" => 1, "lider" => 2, "joven" => 10, "invitado" => 1}, 14,
       %{@supervisores => 1, @lideres => 2, @jovenes => 10, @invitados => 1}},
      {"SG Oak",
       %{"supervisor" => 1, "lider" => 1, "sublider" => 1, "apoyo" => 1, "joven" => 4}, 8,
       %{@supervisores => 1, @lideres => 2, @jovenes => 5, @invitados => 0}},
      {"SG. Maple", %{"lider" => 1, "pastor" => 1, "anfitrion" => 1, "invitado" => 4}, 7,
       %{@supervisores => 1, @lideres => 1, @jovenes => 1, @invitados => 4}},
      {"SG65", %{"lider" => 2, "apoyo" => 1, "joven" => 5}, 8,
       %{@supervisores => 0, @lideres => 2, @jovenes => 6, @invitados => 0}},
      {"SG 518", %{"lider" => 2, "joven" => 6, "invitado" => 3}, 11,
       %{@supervisores => 0, @lideres => 2, @jovenes => 6, @invitados => 3}},
      {"Sg227", %{"lider" => 2, "joven" => 2}, 4,
       %{@supervisores => 0, @lideres => 2, @jovenes => 2, @invitados => 0}},
      {"SG 94", %{"lider" => 2, "joven" => 2}, 4,
       %{@supervisores => 0, @lideres => 2, @jovenes => 2, @invitados => 0}},
      {"HSG 232", %{"lider" => 1, "sublider" => 1, "joven" => 8}, 10,
       %{@supervisores => 0, @lideres => 2, @jovenes => 8, @invitados => 0}}
    ]
    |> Enum.zip(texts)
    |> Enum.with_index(1)
    |> Enum.map(fn {{{group, roles, total, expected}, text}, n} ->
      %{
        n: n,
        text: text,
        group_text: group,
        extraction: %{
          "is_report" => true,
          "groups" => [
            %{
              "group" => group,
              "date" => nil,
              "roles" => roles,
              "unknown_roles" => [],
              "total" => total
            }
          ]
        },
        expected: expected
      }
    end)
  end

  def report(n), do: Enum.find(reports(), &(&1.n == n))

  @doc "Claude response with `tool_use` for a given extraction."
  def claude_tool_response(extraction) do
    %{
      "id" => "msg_test",
      "type" => "message",
      "role" => "assistant",
      "stop_reason" => "tool_use",
      "content" => [
        %{
          "type" => "tool_use",
          "id" => "toolu_test",
          "name" => "record_report",
          "input" => extraction
        }
      ],
      "usage" => %{"input_tokens" => 812, "output_tokens" => 96}
    }
  end
end
