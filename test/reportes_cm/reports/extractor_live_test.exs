defmodule ReportesCm.Reports.ExtractorLiveTest do
  @moduledoc """
  T4 (en vivo) — Los 8 reportes reales contra el **Claude real**.

  No corre por defecto: cuesta tokens y necesita red. Para correrlo:

      ANTHROPIC_API_KEY=sk-... mix test --only live

  Es la prueba que de verdad dice si Claude entiende cómo escriben los líderes;
  los demás tests simulan su respuesta.
  """
  use ExUnit.Case, async: false

  import ReportesCm.ReportFixtures

  alias ReportesCm.Reports.{Extractor, Resolver}

  @moduletag :live
  @moduletag timeout: 120_000

  setup do
    key = System.get_env("ANTHROPIC_API_KEY")
    if is_nil(key), do: raise("ANTHROPIC_API_KEY no está definida")

    %{
      opts: [
        api_key: key,
        model: System.get_env("ANTHROPIC_MODEL", "claude-sonnet-5-5"),
        req_options: []
      ]
    }
  end

  for n <- 1..8 do
    @n n
    test "real report #{n} ends up with the expected categories", %{opts: opts} do
      %{text: text, expected: expected} = report(@n)
      mapping = red_neftali_mapping()

      assert {:ok, extraction, _usage} = Extractor.extract(text, mapping, opts)
      assert [{:ok, resolution}] = Resolver.resolve(extraction, mapping, ~U[2026-11-21 03:30:00Z])

      assert resolution.values == expected,
             "reporte #{@n}: #{inspect(extraction, pretty: true)}"
    end
  end

  test "a greeting is not a report", %{opts: opts} do
    assert {:ok, %{"is_report" => false}, _} =
             Extractor.extract(
               "Bendiciones a todos 🙏 nos vemos el domingo",
               red_neftali_mapping(),
               opts
             )
  end
end
