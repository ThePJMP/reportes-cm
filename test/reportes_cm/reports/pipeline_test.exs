defmodule ReportesCm.Reports.PipelineTest do
  @moduledoc """
  T6 (+T7) — De un mensaje guardado a registros en Church Metrics y respuesta
  en el grupo, pasando por los dos jobs de Oban:

      ParseReport   → Claude (extracción) + Resolver → registros pendientes
      PublishReport → POST /records.json por registro → respuesta en WhatsApp

  Claude, Church Metrics y WAHA responden con `Req.Test`.
  """
  use ReportesCm.DataCase, async: false
  use Oban.Testing, repo: ReportesCm.Repo
  require Ash.Query

  import ReportesCm.ReportFixtures
  import ReportesCm.SetupFixtures

  alias ReportesCm.AI.Anthropic
  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports
  alias ReportesCm.Reports.{Report, ReportRecord}
  alias ReportesCm.Reports.Workers.{ParseReport, PublishReport}
  alias ReportesCm.WhatsApp.Waha
  alias ReportesCm.WhatsApp.Webhook.Message

  # Thursday 20 Nov 2026, 21:30 in Cancún.
  @received_at ~U[2026-11-21 03:30:00Z]

  setup do
    Req.Test.set_req_test_to_shared()
    on_exit(&Req.Test.set_req_test_to_private/0)

    org = demo_network!(%{language: "es"})
    %{org: org, ids: category_ids()}
  end

  # A text the deterministic parser does not recognize, to exercise the Claude path.
  defp free_form(text), do: text <> "\nBendiciones, 3 pendientes"

  defp receive!(org, text) do
    {:ok, report} =
      Reports.receive_message(org, %Message{
        session: org.waha_session,
        message_id: "msg-#{System.unique_integer([:positive])}",
        chat_id: org.report_chat_id,
        sender: "5219981234567@c.us",
        text: text,
        received_at: @received_at
      })

    report
  end

  defp stub_claude(extraction),
    do: Req.Test.stub(Anthropic, &Req.Test.json(&1, claude_tool_response(extraction)))

  defp stub_cm(fun \\ fn _body -> :ok end) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      body = Jason.decode!(body)
      send(test_pid, {:cm_post, body})

      case fun.(body) do
        :ok ->
          conn
          |> Plug.Conn.put_status(201)
          |> Req.Test.json(%{"id" => 10_000 + body["category_id"]})

        {:error, status} ->
          Plug.Conn.send_resp(conn, status, "error")
      end
    end)
  end

  defp stub_waha do
    test_pid = self()

    Req.Test.stub(Waha, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:waha, conn, Jason.decode!(body)})
      Req.Test.json(conn, %{"id" => "true_#{conn.request_path}"})
    end)
  end

  defp reload(report), do: Ash.get!(Report, report.id, authorize?: false)

  defp records(report),
    do:
      ReportRecord
      |> Ash.Query.filter(report_id == ^report.id)
      |> Ash.Query.sort(category_cm_id: :asc)
      |> Ash.read!(authorize?: false)

  defp cm_posts(acc \\ []) do
    receive do
      {:cm_post, body} -> cm_posts([body | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "a template report is read without calling Claude", %{org: org} do
    Req.Test.stub(Anthropic, fn _ -> flunk("no debía llamar a Claude") end)
    stub_waha()
    stub_cm()

    report = receive!(org, "Reporte de asistencia SG 518\n\n2 líderes\n5 jóvenes\n1 invitado")
    assert :ok = perform_job(ParseReport, %{"report_id" => report.id})

    report = reload(report)
    assert report.status == :parsed
    assert report.extraction["source"] == "parser"
    assert report.input_tokens == 0
    assert length(records(report)) > 0
  end

  describe "limits before calling Claude" do
    setup %{org: org} do
      Req.Test.stub(Anthropic, fn _ -> flunk("no debía llamar a Claude") end)
      stub_waha()
      %{text: free_form("Reporte de SG 518\n5 jóvenes"), org: org}
    end

    defp limited(report, reason) do
      assert :ok = perform_job(ParseReport, %{"report_id" => report.id})
      report = reload(report)
      assert report.status == :needs_review
      assert report.review == %{"limit" => reason}
      assert report.input_tokens == nil
      assert_received {:waha, _, %{"text" => _}}
    end

    test "a text that is too long", %{org: org, text: text} do
      limited(receive!(org, text <> String.duplicate("x", 2100)), "too_long")
    end

    test "a leader who already used Claude too many times today", %{org: org, text: text} do
      Application.put_env(:reportes_cm, ReportesCm.Reports.Limits, leader_daily: 1)
      on_exit(fn -> Application.delete_env(:reportes_cm, ReportesCm.Reports.Limits) end)

      used = receive!(org, "otro mensaje")
      Ash.update!(used, %{input_tokens: 10, output_tokens: 5}, authorize?: false)
      limited(receive!(org, text), "leader_cap")
    end

    test "an organization over its daily token budget", %{org: org, text: text} do
      Application.put_env(:reportes_cm, ReportesCm.Reports.Limits, org_daily_tokens: 100)
      on_exit(fn -> Application.delete_env(:reportes_cm, ReportesCm.Reports.Limits) end)

      used = receive!(org, "otro mensaje")
      Ash.update!(used, %{input_tokens: 90, output_tokens: 20}, authorize?: false)
      limited(receive!(org, text), "budget")
    end
  end

  describe "a report that names no group" do
    test "uses the leader's default campus", %{org: org} do
      %{text: text, extraction: extraction} = report(5)
      text = free_form(text)
      stub_claude(update_in(extraction, ["groups", Access.at(0)], &Map.put(&1, "group", nil)))
      report = receive!(org, text)

      campus =
        ReportesCm.Setup.Campus
        |> Ash.Query.filter(organization_id == ^org.id and cm_id == 221)
        |> Ash.read_one!(authorize?: false)

      org.id
      |> then(
        &ReportesCm.Setup.request_leader!(%{organization_id: &1, chat_ids: [report.chat_id]},
          authorize?: false
        )
      )
      |> ReportesCm.Setup.edit_leader!(%{campus_ids: [campus.id]}, authorize?: false)

      assert :ok = perform_job(ParseReport, %{"report_id" => report.id})
      assert %{status: status} = reload(report)
      assert status in [:parsed, :posted]
      assert records(report) != []
    end
  end

  describe "a report for another campus than the leader's" do
    setup %{org: org} do
      %{text: text, extraction: extraction} = report(5)
      text = free_form(text)
      stub_claude(extraction)
      report = receive!(org, text)

      own =
        ReportesCm.Setup.Campus
        |> Ash.Query.filter(organization_id == ^org.id and cm_id == 221)
        |> Ash.read_one!(authorize?: false)

      org.id
      |> then(
        &ReportesCm.Setup.request_leader!(%{organization_id: &1, chat_ids: [report.chat_id]},
          authorize?: false
        )
      )
      |> ReportesCm.Setup.edit_leader!(%{campus_ids: [own.id]}, authorize?: false)

      stub_waha()
      %{report: report}
    end

    test "goes to review, tells the leader, and is not posted", %{report: report} do
      assert :ok = perform_job(ParseReport, %{"report_id" => report.id})

      assert reload(report).status == :needs_review
      assert records(report) == []
      assert_received {:waha, _, %{"text" => text}}
      assert text =~ "asignada"
    end

    test "an admin approval lets it through", %{report: report} do
      :ok = perform_job(ParseReport, %{"report_id" => report.id})

      Ash.update!(reload(report), %{status: :received, review: %{"allow_other_campus" => true}},
        authorize?: false
      )

      assert :ok = perform_job(ParseReport, %{"report_id" => report.id})
      assert reload(report).status == :parsed
      assert records(report) != []
    end
  end

  describe "a report sent privately" do
    setup %{org: org} do
      %{text: text, extraction: extraction} = report(5)
      text = free_form(text)
      stub_claude(extraction)

      {:ok, report} =
        Reports.receive_message(org, %Message{
          session: org.waha_session,
          message_id: "priv-1",
          chat_id: "77@lid",
          sender: "77@lid",
          text: text,
          received_at: @received_at
        })

      ReportesCm.Setup.request_leader!(
        %{organization_id: org.id, chat_ids: ["77@lid"], name: "Ana"},
        authorize?: false
      )

      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      stub_cm()
      stub_waha()
      %{report: report}
    end

    test "confirms to the leader and publishes the summary in the group", %{
      org: org,
      report: report
    } do
      assert :ok = perform_job(PublishReport, %{"report_id" => report.id})

      assert_received {:waha, _, private}
      assert private["chatId"] == "77@lid"
      assert private["reply_to"] == "priv-1"

      assert_received {:waha, _, group}
      assert group["chatId"] == org.report_chat_id
      assert group["text"] =~ "✅ SG 518"
      assert group["text"] =~ "Reportó: Ana"
      refute group["text"] =~ "77"
    end
  end

  describe "a good report" do
    setup %{org: org} do
      %{text: text, extraction: extraction} = report(5)
      text = free_form(text)
      stub_claude(extraction)
      %{report: receive!(org, text)}
    end

    test "ParseReport stores the extraction and one pending record per category", %{
      report: report,
      ids: ids
    } do
      assert :ok = perform_job(ParseReport, %{"report_id" => report.id})

      report = reload(report)
      assert report.status == :parsed
      assert report.extraction["groups"] |> hd() |> Map.get("group") == "SG 518"
      assert report.input_tokens == 812
      assert report.output_tokens == 96

      assert [
               %{category_cm_id: s, value: 0},
               %{category_cm_id: l, value: 2},
               %{category_cm_id: j, value: 6},
               %{category_cm_id: i, value: 3}
             ] = records(report)

      assert {s, l, j, i} == {ids.supervisores, ids.lideres, ids.jovenes, ids.invitados}
      assert Enum.all?(records(report), &(&1.status == :pending and &1.campus_cm_id == 518))
      assert_enqueued(worker: PublishReport, args: %{"report_id" => report.id})
    end

    test "PublishReport posts every record to Church Metrics and replies in the group", %{
      org: org,
      report: report
    } do
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      stub_cm()
      stub_waha()

      assert :ok = perform_job(PublishReport, %{"report_id" => report.id})

      posts = cm_posts()
      assert length(posts) == 4

      for post <- posts do
        assert post["campus_id"] == 518
        assert post["service_time_id"] == 9518
        assert post["service_date_time"] == "2026-11-20T20:00:00Z"
        assert post["service_timezone"] == "Mexico City"
        assert post["replaces"] == true
      end

      assert reload(report).status == :posted
      assert Enum.all?(records(report), &(&1.status == :posted and is_integer(&1.cm_record_id)))

      assert_received {:waha, conn, reply}
      assert conn.request_path == "/api/sendText"
      assert Plug.Conn.get_req_header(conn, "x-api-key") == ["waha-key"]
      assert reply["session"] == org.waha_session
      assert reply["chatId"] == org.report_chat_id
      assert reply["reply_to"] == report.message_id
      assert reply["text"] =~ "✅ SG 518"
      refute_received {:waha, _, _}
    end

    test "if one record fails, the retry only sends the missing one", %{report: report, ids: ids} do
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      stub_waha()
      jovenes = ids.jovenes
      stub_cm(fn %{"category_id" => cat} -> if cat == jovenes, do: {:error, 503}, else: :ok end)

      assert {:error, _} = perform_job(PublishReport, %{"report_id" => report.id})
      assert length(cm_posts()) == 4
      assert reload(report).status == :parsed
      refute_received {:waha, _, _}

      stub_cm()
      assert :ok = perform_job(PublishReport, %{"report_id" => report.id})

      assert [%{"category_id" => ^jovenes}] = cm_posts()
      assert reload(report).status == :posted
    end

    test "on the last attempt the report is marked failed and the leader is told", %{
      report: report
    } do
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      stub_waha()
      stub_cm(fn _ -> {:error, 503} end)

      assert {:error, _} = perform_job(PublishReport, %{"report_id" => report.id}, attempt: 1)
      assert reload(report).status == :parsed

      assert :ok = perform_job(PublishReport, %{"report_id" => report.id}, attempt: 10)
      assert reload(report).status == :failed
      assert_received {:waha, _, %{"text" => text}}
      assert text =~ "No pude publicar"
    end

    test "a campus that disappeared fails the report instead of crashing", %{report: report} do
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      stub_waha()
      stub_cm()

      import Ecto.Query
      ReportesCm.Repo.update_all(from(r in "report_records"), set: [campus_cm_id: 999_999])

      assert :ok = perform_job(PublishReport, %{"report_id" => report.id})
      assert reload(report).status == :failed
      assert cm_posts() == []
    end

    test "running ParseReport again does not duplicate records", %{report: report} do
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      assert length(records(report)) == 4
    end
  end

  test "a report whose total does not add up is not posted and the leader is told", %{org: org} do
    stub_claude(%{
      "is_report" => true,
      "groups" => [
        %{
          "group" => "SG 518",
          "date" => nil,
          "roles" => %{"lider" => 2, "joven" => 7},
          "unknown_roles" => [],
          "total" => 10
        }
      ]
    })

    stub_waha()
    stub_cm(fn _ -> flunk("no debía publicar en Church Metrics") end)

    report = receive!(org, "SG 518 2 líderes 7 jóvenes total 10")
    assert :ok = perform_job(ParseReport, %{"report_id" => report.id})

    report = reload(report)
    assert report.status == :needs_review
    assert records(report) == []
    refute_enqueued(worker: PublishReport)

    assert_received {:waha, _conn, %{"text" => text, "reply_to" => reply_to}}
    assert text =~ "10"
    assert reply_to == report.message_id
  end

  test "a message that is not a report is ignored silently", %{org: org} do
    stub_claude(%{"is_report" => false, "groups" => []})
    stub_waha()

    report = receive!(org, "Bendiciones a todos 🙏")
    assert :ok = perform_job(ParseReport, %{"report_id" => report.id})

    assert reload(report).status == :ignored
    refute_received {:waha, _, _}
  end

  test "if Claude is down the job fails so Oban retries it", %{org: org} do
    Req.Test.stub(Anthropic, &Plug.Conn.send_resp(&1, 529, "overloaded"))

    report = receive!(org, "Hoy fuimos siete en SG 518")
    assert {:error, _} = perform_job(ParseReport, %{"report_id" => report.id})
    assert reload(report).status == :received
  end

  test "a billing error marks the report failed with the reason, without retrying", %{org: org} do
    Req.Test.stub(Anthropic, fn conn ->
      Plug.Conn.send_resp(conn, 400, ~s({"error":{"message":"credit balance is too low"}}))
    end)

    report = receive!(org, "Hoy fuimos siete en SG 518")
    assert :ok = perform_job(ParseReport, %{"report_id" => report.id})

    reloaded = reload(report)
    assert reloaded.status == :failed
    assert reloaded.review["error"] =~ "credit balance"
  end

  describe "a correction" do
    defp correction(group) do
      %{
        "is_report" => true,
        "is_correction" => true,
        "groups" => [Map.merge(base_group(), group)]
      }
    end

    defp base_group,
      do: %{
        "group" => "SG 518",
        "date" => nil,
        "roles" => %{"joven" => 7},
        "unknown_roles" => [],
        "total" => nil
      }

    defp publish!(org, text) do
      report = receive!(org, text)
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      :ok = perform_job(PublishReport, %{"report_id" => report.id})
      report
    end

    test "only overwrites the categories it mentions and says what changed", %{org: org, ids: ids} do
      stub_cm()
      stub_waha()
      publish!(org, "Reporte de asistencia SG 518\n2 líderes\n5 jóvenes")
      _ = cm_posts()

      stub_claude(correction(%{}))
      report = publish!(org, "Perdón, en SG 518 eran 7 jóvenes")

      jovenes = ids.jovenes
      assert [%{"category_id" => ^jovenes, "value" => 7, "replaces" => true}] = cm_posts()
      assert reload(report).status == :posted

      assert_received {:waha, _, %{"text" => "✏️" <> _ = text}}
      assert text =~ "5 → 7"
    end

    test "with no previous report it is not published and the leader is told", %{org: org} do
      stub_cm()
      stub_waha()
      stub_claude(correction(%{}))

      report = receive!(org, "Perdón, en SG 518 eran 7 jóvenes")
      :ok = perform_job(ParseReport, %{"report_id" => report.id})

      assert reload(report).status == :needs_review
      assert records(report) == []
      assert cm_posts() == []
      assert_received {:waha, _, %{"text" => text}}
      assert text =~ "Envíalo completo"
    end
  end

  describe "an outlier value" do
    setup %{org: org, ids: ids} do
      # Five prior weeks of ~5 jóvenes at SG 518.
      for {v, i} <- Enum.with_index([5, 4, 6, 5, 5]) do
        ReportesCm.Reports.CmRecord
        |> Ash.Changeset.for_create(:upsert, %{
          organization_id: org.id,
          cm_id: 9000 + i,
          campus_cm_id: 518,
          category_cm_id: ids.jovenes,
          service_at: DateTime.new!(Date.add(~D[2026-11-12], -7 * i), ~T[15:00:00]),
          week_reference: 2700 - i,
          value: v
        })
        |> Ash.create!(authorize?: false)
      end

      stub_cm()
      stub_waha()
      %{text: text, extraction: extraction} = report(5)

      extraction =
        update_in(
          extraction,
          ["groups", Access.at(0)],
          &%{&1 | "roles" => %{&1["roles"] | "joven" => 50}, "total" => 55}
        )

      stub_claude(extraction)
      %{report: receive!(org, free_form(text))}
    end

    test "is held, nothing is published, and the leader is asked", %{report: report} do
      assert :ok = perform_job(ParseReport, %{"report_id" => report.id})

      report = reload(report)
      assert report.status == :needs_confirmation
      assert records(report) == []
      assert cm_posts() == []
      assert_received {:waha, _, %{"text" => "⚠️" <> _ = text}}
      assert text =~ "50"
    end

    test "«sí» publishes it directly without calling Claude again", %{org: org, report: report} do
      :ok = perform_job(ParseReport, %{"report_id" => report.id})

      Req.Test.stub(Anthropic, fn _ -> flunk("no debe volver a llamar a Claude") end)

      reply = %Message{
        session: org.waha_session,
        message_id: "msg-si",
        chat_id: report.chat_id,
        sender: report.sender,
        text: "Sí",
        received_at: @received_at
      }

      assert :confirmed = Reports.confirm_pending(org, reply)
      assert_enqueued(worker: ParseReport, args: %{"report_id" => report.id})
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      :ok = perform_job(PublishReport, %{"report_id" => report.id})

      assert reload(report).status == :posted
      assert Enum.any?(cm_posts(), &(&1["value"] == 50))
    end

    test "a stray «sí» or a long message confirms nothing", %{org: org, report: report} do
      :ok = perform_job(ParseReport, %{"report_id" => report.id})

      msg = fn text ->
        %Message{
          session: org.waha_session,
          message_id: "m",
          chat_id: report.chat_id,
          sender: "x",
          text: text,
          received_at: @received_at
        }
      end

      assert :none = Reports.confirm_pending(org, msg.("sí pero mejor lo reviso con el pastor"))
      assert :none = Reports.confirm_pending(org, msg.("hola"))
      assert reload(report).status == :needs_confirmation
    end
  end

  describe "notes" do
    setup %{org: org} do
      %{text: text, extraction: extraction} = report(5)
      extraction = put_in(extraction, ["groups", Access.at(0), "notes"], "Vino una visita")
      stub_claude(extraction)
      stub_waha()
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        {:ok, raw, conn} = Plug.Conn.read_body(conn)
        body = Jason.decode!(raw)
        send(test_pid, {:cm_path, conn.request_path, body})
        conn |> Plug.Conn.put_status(201) |> Req.Test.json(%{"id" => 1})
      end)

      %{report: receive!(org, free_form(text))}
    end

    defp run!(report) do
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      :ok = perform_job(PublishReport, %{"report_id" => report.id})
    end

    test "are not sent unless the organization turns them on", %{report: report} do
      run!(report)
      refute_received {:cm_path, "/api/v1/notes.json", _}
    end

    test "are sent once the report is published", %{org: org, report: report} do
      org |> Ash.update!(%{publish_notes: true}, authorize?: false)
      run!(report)

      assert_received {:cm_path, "/api/v1/notes.json",
                       %{"text" => "Vino una visita", "campus_id" => 518}}
    end

    test "are not sent for an unpublished report", %{org: org, report: report} do
      org |> Ash.update!(%{publish_notes: true}, authorize?: false)

      unknown = %{
        "is_report" => true,
        "groups" => [
          %{
            "group" => "Grupo inexistente",
            "date" => nil,
            "roles" => %{"joven" => 3},
            "unknown_roles" => [],
            "total" => nil,
            "notes" => "Vino una visita"
          }
        ]
      }

      stub_claude(unknown)
      :ok = perform_job(ParseReport, %{"report_id" => report.id})
      refute_received {:cm_path, _, _}
    end
  end
end
