defmodule ReportesCm.Reports.LearningTest do
  use ReportesCm.DataCase, async: false

  import ReportesCm.ReportFixtures
  import ReportesCm.SetupFixtures

  alias ReportesCm.AI.Anthropic
  alias ReportesCm.Reports
  alias ReportesCm.Reports.{Learning, Mapping, Report}
  alias ReportesCm.Reports.Workers.ParseReport
  alias ReportesCm.Setup.SynonymSuggestion
  alias ReportesCm.WhatsApp.Webhook.Message

  use Oban.Testing, repo: ReportesCm.Repo

  setup do
    org = demo_network!()
    %{org: org, mapping: Mapping.load(org)}
  end

  defp extraction(labels),
    do: %{"groups" => [%{"role_labels" => labels}]}

  defp all, do: Ash.read!(SynonymSuggestion, authorize?: false)

  test "an unknown written label becomes a pending suggestion, then counts up", %{
    org: org,
    mapping: mapping
  } do
    ex = extraction([%{"written" => "liderer", "role" => "lider"}])

    assert 1 = Learning.suggest(org, ex, mapping)
    assert [%{text: "liderer", role_key: "lider", count: 1, status: :pending}] = all()

    Learning.suggest(org, ex, mapping)
    assert [%{count: 2}] = all()
  end

  test "known names, unknown role keys and blanks are ignored", %{org: org, mapping: mapping} do
    ex =
      extraction([
        %{"written" => "Jóvenes", "role" => "joven"},
        %{"written" => "joven", "role" => "joven"},
        %{"written" => "algo", "role" => "no_existe"},
        %{"written" => "  ", "role" => "lider"},
        %{"written" => String.duplicate("x", 41), "role" => "lider"}
      ])

    assert 0 = Learning.suggest(org, ex, mapping)
    assert all() == []
  end

  test "a dismissed suggestion is not reopened", %{org: org, mapping: mapping} do
    ex = extraction([%{"written" => "liderer", "role" => "lider"}])
    Learning.suggest(org, ex, mapping)
    [s] = all()
    Ash.update!(s, %{status: :dismissed}, action: :resolve, authorize?: false)

    Learning.suggest(org, ex, mapping)
    assert [%{status: :dismissed}] = all()
  end

  test "the Claude path suggests, the parser path does not", %{org: org} do
    Req.Test.set_req_test_to_shared()
    on_exit(&Req.Test.set_req_test_to_private/0)

    %{extraction: base} = report(5)

    ex =
      update_in(
        base,
        ["groups", Access.at(0)],
        &Map.put(&1, "role_labels", [%{"written" => "liderer", "role" => "lider"}])
      )

    Req.Test.stub(Anthropic, &Req.Test.json(&1, claude_tool_response(ex)))
    Req.Test.stub(ReportesCm.WhatsApp.Waha, &Req.Test.json(&1, %{"id" => "x"}))

    receive! = fn text ->
      {:ok, r} =
        Reports.receive_message(org, %Message{
          session: org.waha_session,
          message_id: "m-#{System.unique_integer([:positive])}",
          chat_id: org.report_chat_id,
          sender: "5219981234567@c.us",
          text: text,
          received_at: ~U[2026-11-21 03:30:00Z]
        })

      r
    end

    parsed = receive!.("Reporte de asistencia SG 518\n2 líderes\n5 jóvenes")
    perform_job(ParseReport, %{"report_id" => parsed.id})
    assert Ash.get!(Report, parsed.id, authorize?: false).extraction["source"] == "parser"
    assert all() == []

    claude = receive!.("Hoy fuimos siete en SG 518\nBendiciones hermanos")
    perform_job(ParseReport, %{"report_id" => claude.id})
    assert [%{text: "liderer"}] = all()
  end
end
