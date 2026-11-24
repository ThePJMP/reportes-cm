defmodule ReportesCm.Reports.ExtractorTest do
  @moduledoc """
  T4 — Claude convierte el texto libre del reporte en conteos **por rol**,
  usando tool use con un esquema armado desde el mapeo de cada organización.

  «El modelo propone, el código decide»: aquí solo se prueba que la petición
  lleve el esquema correcto y que la respuesta se valide; mapear roles a
  categorías y verificar el total es trabajo del `Resolver` (T5).
  """
  use ExUnit.Case, async: true

  import ReportesCm.ReportFixtures

  alias ReportesCm.AI.Anthropic
  alias ReportesCm.Reports.Extractor

  setup do
    %{mapping: red_neftali_mapping()}
  end

  defp stub_extraction(extraction) do
    test_pid = self()

    Req.Test.stub(Anthropic, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:request, Jason.decode!(body)})
      Req.Test.json(conn, claude_tool_response(extraction))
    end)
  end

  describe "the request" do
    test "forces the record_report tool and sends the report text verbatim", %{mapping: mapping} do
      %{text: text, extraction: extraction} = report(5)
      stub_extraction(extraction)

      assert {:ok, _, _usage} = Extractor.extract(text, mapping)
      assert_received {:request, body}

      assert body["tool_choice"] == %{"type" => "tool", "name" => "record_report"}
      assert [%{"name" => "record_report", "input_schema" => _}] = body["tools"]
      assert [%{"role" => "user", "content" => content}] = body["messages"]
      assert content =~ text
    end

    test "the schema's role keys come from the organization's mapping", %{mapping: mapping} do
      stub_extraction(report(1).extraction)
      {:ok, _, _} = Extractor.extract(report(1).text, mapping)
      assert_received {:request, body}

      [%{"input_schema" => schema}] = body["tools"]
      roles_schema = get_in(schema, ["properties", "groups", "items", "properties", "roles"])

      assert roles_schema["properties"] |> Map.keys() |> Enum.sort() ==
               ~w(anfitrion apoyo invitado joven lider pastor sublider supervisor)

      assert roles_schema["additionalProperties"] == false
    end

    test "notes and tags are accepted; a tag outside the list is rejected", %{mapping: mapping} do
      %{text: text, extraction: extraction} = report(5)

      group = fn extra ->
        update_in(extraction, ["groups", Access.at(0)], &Map.merge(&1, extra))
      end

      stub_extraction(group.(%{"notes" => "Vino una visita", "tags" => ["visita"]}))

      assert {:ok, %{"groups" => [%{"notes" => "Vino una visita"}]}, _} =
               Extractor.extract(text, mapping)

      stub_extraction(group.(%{"notes" => "x", "tags" => ["otra"]}))
      assert {:error, :invalid_output} = Extractor.extract(text, mapping)
    end

    test "another organization gets another schema" do
      mapping = %{
        red_neftali_mapping()
        | roles: [
            %{key: "adulto", label: "Adulto", synonyms: ["adultos"], category_cm_id: 1},
            %{key: "nino", label: "Niño", synonyms: ["niños", "kids"], category_cm_id: 2}
          ]
      }

      stub_extraction(%{"is_report" => false, "groups" => []})
      {:ok, _, _} = Extractor.extract("Bendiciones", mapping)
      assert_received {:request, body}

      [%{"input_schema" => schema}] = body["tools"]

      assert get_in(schema, ["properties", "groups", "items", "properties", "roles", "properties"])
             |> Map.keys()
             |> Enum.sort() == ["adulto", "nino"]
    end

    test "the system prompt lists role labels, synonyms and group names with aliases", %{
      mapping: mapping
    } do
      stub_extraction(report(3).extraction)
      {:ok, _, _} = Extractor.extract(report(3).text, mapping)
      assert_received {:request, %{"system" => [%{"text" => system}]}}

      assert system =~ "sublider"
      assert system =~ "sub líder"
      assert system =~ "anfitriona"
      assert system =~ "CJ Chichén Itzá"
      assert system =~ "Haciendas"
      # Reglas que importan: no contar lo que no es persona y no inventar números.
      assert system =~ "no son personas"
      assert system =~ "No inventes"
    end
  end

  describe "the answer" do
    test "returns Claude's extraction and the token usage", %{mapping: mapping} do
      %{text: text, extraction: extraction} = report(2)
      stub_extraction(extraction)

      assert {:ok, ^extraction, %{input_tokens: 812, output_tokens: 96}} =
               Extractor.extract(text, mapping)
    end

    test "a message that is not a report comes back as is_report=false", %{mapping: mapping} do
      stub_extraction(%{"is_report" => false, "groups" => []})

      assert {:ok, %{"is_report" => false, "groups" => []}, _} =
               Extractor.extract("Bendiciones a todos 🙏", mapping)
    end

    test "unknown role keys or negative / non-integer counts are rejected", %{mapping: mapping} do
      for bad_roles <- [
            %{"pastorcito" => 1},
            %{"joven" => -1},
            %{"joven" => 2.5},
            %{"joven" => "dos"}
          ] do
        stub_extraction(%{
          "is_report" => true,
          "groups" => [
            %{
              "group" => "CJ 94",
              "date" => nil,
              "roles" => bad_roles,
              "unknown_roles" => [],
              "total" => nil
            }
          ]
        })

        assert {:error, :invalid_output} = Extractor.extract("x", mapping),
               "aceptó #{inspect(bad_roles)}"
      end
    end

    test "a malformed date is rejected", %{mapping: mapping} do
      stub_extraction(%{
        "is_report" => true,
        "groups" => [
          %{
            "group" => "CJ 94",
            "date" => "jueves",
            "roles" => %{"joven" => 2},
            "unknown_roles" => [],
            "total" => 2
          }
        ]
      })

      assert {:error, :invalid_output} = Extractor.extract("x", mapping)
    end

    test "an answer without tool_use is an error", %{mapping: mapping} do
      Req.Test.stub(Anthropic, fn conn ->
        Req.Test.json(conn, %{
          "content" => [%{"type" => "text", "text" => "No sé"}],
          "usage" => %{}
        })
      end)

      assert {:error, :no_tool_use} = Extractor.extract("x", mapping)
    end

    test "HTTP errors are passed through", %{mapping: mapping} do
      Req.Test.stub(Anthropic, &Plug.Conn.send_resp(&1, 529, "overloaded"))
      assert {:error, {:http, 529}} = Extractor.extract("x", mapping)
    end

    test "billing/auth errors are permanent and carry the API message", %{mapping: mapping} do
      Req.Test.stub(Anthropic, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(400, ~s({"error":{"message":"credit balance is too low"}}))
      end)

      assert {:error, {:permanent, 400, "credit balance is too low"}} =
               Extractor.extract("x", mapping)
    end
  end
end
