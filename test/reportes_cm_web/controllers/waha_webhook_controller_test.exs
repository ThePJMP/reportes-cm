defmodule ReportesCmWeb.WahaWebhookControllerTest do
  @moduledoc """
  T3 (HTTP) — `POST /webhooks/waha`.

  La organización se encuentra por `session`; la firma se verifica con el
  secreto de esa organización sobre el cuerpo **crudo**. Solo se guarda lo
  que viene de un privado de un líder autorizado; los grupos se descartan y
  quien escribe por primera vez queda pendiente de autorización.
  """
  use ReportesCmWeb.ConnCase, async: true
  use Oban.Testing, repo: ReportesCm.Repo
  require Ash.Query

  import ReportesCm.SetupFixtures

  alias ReportesCm.Reports.Report
  alias ReportesCm.Setup
  alias ReportesCm.Setup.Leader
  alias ReportesCm.Reports.Workers.ParseReport
  alias ReportesCm.WebhookEvents, as: Events

  setup do
    org = organization!(%{language: "es"})
    %{org: org}
  end

  defp deliver(conn, event, opts \\ []) do
    body = Jason.encode!(event)
    signature = Keyword.get(opts, :signature, Events.sign(body))

    conn
    |> put_req_header("content-type", "application/json")
    |> then(&if signature, do: put_req_header(&1, "x-webhook-hmac", signature), else: &1)
    |> put_req_header("x-webhook-hmac-algorithm", "sha512")
    |> post(~p"/webhooks/waha", body)
  end

  @private "5219981234567@c.us"

  defp event_for(org, opts \\ []) do
    Events.event(%{
      "session" => org.waha_session,
      "payload" => %{
        "from" => Keyword.get(opts, :chat, @private),
        "_data" => %{"pushName" => "Ana"}
      }
    })
  end

  defp authorize!(org, chat \\ @private) do
    org
    |> then(
      &Setup.request_leader!(%{organization_id: &1.id, chat_ids: [chat]}, authorize?: false)
    )
    |> Setup.authorize_leader!(authorize?: false)
  end

  defp leaders(org),
    do: Leader |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)

  defp reports(org),
    do: Report |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)

  test "a private report from an authorized leader is stored and queued for parsing", %{
    conn: conn,
    org: org
  } do
    authorize!(org)
    conn = deliver(conn, event_for(org))
    assert response(conn, 200)

    assert [report] = reports(org)
    assert report.status == :received
    assert report.chat_id == @private
    assert report.sender == @private
    assert report.text =~ "CJ 518"

    assert_enqueued(worker: ParseReport, args: %{"report_id" => report.id})
  end

  defp photo_event(org) do
    event = event_for(org)

    payload =
      Map.merge(event["payload"], %{
        "body" => "",
        "hasMedia" => true,
        "media" => %{"url" => "http://waha:3000/api/files/a.jpg", "mimetype" => "image/jpeg"}
      })

    Map.put(event, "payload", payload)
  end

  test "a photo from an authorized leader is queued for storing, twice only once", %{
    conn: conn,
    org: org
  } do
    authorize!(org)
    assert deliver(conn, photo_event(org)) |> response(200)
    assert deliver(build_conn(), photo_event(org)) |> response(200)

    assert [_one] = all_enqueued(worker: ReportesCm.Reports.Workers.StorePhoto)
    assert reports(org) == []
  end

  test "a photo from someone not authorized is dropped", %{conn: conn, org: org} do
    assert deliver(conn, photo_event(org)) |> response(200)
    refute_enqueued(worker: ReportesCm.Reports.Workers.StorePhoto)
  end

  test "the same message delivered twice is stored once", %{conn: conn, org: org} do
    authorize!(org)
    event = event_for(org)
    deliver(conn, event)
    deliver(build_conn(), event)

    assert [report] = reports(org)
    assert [_one] = all_enqueued(worker: ParseReport, args: %{"report_id" => report.id})
  end

  describe "a first-time sender" do
    setup %{org: org} do
      test = self()

      Req.Test.stub(ReportesCm.WhatsApp.Waha, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:waha, Jason.decode!(body)})
        Req.Test.json(conn, %{})
      end)

      campus =
        Setup.upsert_campus!(
          %{organization_id: org.id, cm_id: 518, name: "CJ 518", cm_timezone: "America/Cancun"},
          authorize?: false
        )

      %{campus: campus}
    end

    defp send_text(org, id, text) do
      event = event_for(org)
      payload = Map.merge(event["payload"], %{"id" => id, "body" => text})
      deliver(build_conn(), Map.put(event, "payload", payload))
    end

    test "naming a group: held without AI, the group is remembered and confirmed", %{
      org: org,
      campus: campus
    } do
      assert send_text(org, "m1", "Reporte CJ 518\n2 líderes") |> response(200)

      assert [%{status: :pending, name: "Ana", requested_campus_ids: [id]}] = leaders(org)
      assert id == campus.id
      assert [%{status: :held, message_id: "m1"}] = reports(org)
      refute_enqueued(worker: ParseReport)
      assert_received {:waha, %{"chatId" => @private, "text" => text}}
      assert text =~ "CJ 518"
    end

    test "without a group: held, and asked which group once per message", %{org: org} do
      assert send_text(org, "m1", "Hola, buenas noches") |> response(200)

      assert [%{status: :pending, requested_campus_ids: []}] = leaders(org)
      assert [%{status: :held}] = reports(org)
      assert_received {:waha, %{"chatId" => @private, "text" => text}}
      assert text =~ "¿de qué grupo reportas?"
    end

    test "a repeated delivery is held and answered once", %{org: org} do
      assert send_text(org, "m1", "hola") |> response(200)
      assert send_text(org, "m1", "hola") |> response(200)

      assert [_] = reports(org)
      assert_received {:waha, _}
      refute_received {:waha, _}
    end

    test "after 3 held messages everything else is ignored in silence", %{org: org} do
      for n <- 1..5, do: assert(send_text(org, "m#{n}", "hola #{n}") |> response(200))

      assert length(reports(org)) == 3
      for _ <- 1..3, do: assert_received({:waha, _})
      refute_received {:waha, _}
    end

    test "long text is cut and nothing reaches the parser", %{org: org} do
      assert send_text(org, "m1", String.duplicate("a", 5000)) |> response(200)

      assert [%{text: text}] = reports(org)
      assert String.length(text) == 1000
      refute_enqueued(worker: ParseReport)
    end
  end

  test "a leader arriving as @lid gets their phone resolved through WAHA", %{
    conn: conn,
    org: org
  } do
    Req.Test.stub(ReportesCm.WhatsApp.Waha, fn conn ->
      case conn.method do
        "GET" -> Req.Test.json(conn, %{"lid" => "99@lid", "pn" => "5219981037406@c.us"})
        _ -> Req.Test.json(conn, %{})
      end
    end)

    assert deliver(conn, event_for(org, chat: "99@lid")) |> response(200)
    assert [%{chat_ids: ["99@lid"], phones: ["5219981037406"]}] = leaders(org)
  end

  test "a @c.us sender already carries the phone", %{conn: conn, org: org} do
    Req.Test.stub(ReportesCm.WhatsApp.Waha, &Req.Test.json(&1, %{}))
    assert deliver(conn, event_for(org)) |> response(200)
    assert [%{phones: ["5219981234567"]}] = leaders(org)
  end

  test "a revoked leader is ignored silently", %{conn: conn, org: org} do
    org |> authorize!() |> Setup.revoke_leader!(authorize?: false)

    assert deliver(conn, event_for(org)) |> response(200)
    assert reports(org) == []
  end

  test "group messages are discarded, even from authorized numbers", %{conn: conn, org: org} do
    authorize!(org)
    conn = deliver(conn, event_for(org, chat: org.report_chat_id))

    assert response(conn, 200)
    assert reports(org) == []
    assert leaders(org) |> length() == 1
  end

  test "a bad signature is 401 and nothing is stored", %{conn: conn, org: org} do
    conn = deliver(conn, event_for(org), signature: String.duplicate("0", 128))

    assert response(conn, 401)
    assert reports(org) == []
  end

  test "a missing signature is 401", %{conn: conn, org: org} do
    conn = deliver(conn, event_for(org), signature: nil)
    assert response(conn, 401)
  end

  test "an unknown session is acknowledged and ignored", %{conn: conn, org: org} do
    event = Map.put(event_for(org), "session", "no-existe")
    conn = deliver(conn, event)

    assert response(conn, 200)
    assert reports(org) == []
  end

  test "non-message events and the bot's own messages are ignored", %{conn: conn, org: org} do
    deliver(conn, Map.put(event_for(org), "event", "message.ack"))
    deliver(build_conn(), put_in(event_for(org), ["payload", "fromMe"], true))

    assert reports(org) == []
  end

  describe "one leader, several ids" do
    setup do
      Req.Test.stub(ReportesCm.WhatsApp.Waha, fn conn ->
        case conn.method do
          "GET" -> Req.Test.json(conn, %{"lid" => "99@lid", "pn" => "5219981234567@c.us"})
          _ -> Req.Test.json(conn, %{})
        end
      end)
    end

    test "the same person arriving as @lid joins the leader that has their phone", %{
      conn: conn,
      org: org
    } do
      leader = authorize!(org)
      Setup.attach_leader_ids!(leader, %{phones: ["5219981234567"]}, authorize?: false)

      assert deliver(conn, event_for(org, chat: "99@lid")) |> response(200)

      assert [%{chat_ids: ids, status: :authorized}] = leaders(org)
      assert Enum.sort(ids) == ["5219981234567@c.us", "99@lid"]
      assert [_report] = reports(org)
    end

    test "a revoked leader stays revoked when a new id arrives with their phone", %{
      conn: conn,
      org: org
    } do
      leader = authorize!(org)
      leader = Setup.attach_leader_ids!(leader, %{phones: ["5219981234567"]}, authorize?: false)
      Setup.revoke_leader!(leader, authorize?: false)

      assert deliver(conn, event_for(org, chat: "99@lid")) |> response(200)

      assert [%{chat_ids: ids, status: :revoked}] = leaders(org)
      assert "99@lid" in ids
      assert reports(org) == []
    end

    test "a second id that is already known is not added twice", %{conn: conn, org: org} do
      authorize!(org, "99@lid")
      assert deliver(conn, event_for(org, chat: "99@lid")) |> response(200)
      assert [%{chat_ids: ["99@lid"]}] = leaders(org)
    end

    test "an admin merges a pending duplicate into an existing leader", %{org: org} do
      keep = authorize!(org)

      dup =
        Setup.request_leader!(%{organization_id: org.id, chat_ids: ["7@lid"], phones: ["52199"]},
          authorize?: false
        )

      merged = ReportesCm.Setup.Leaders.merge(dup, keep)

      assert Enum.sort(merged.chat_ids) == Enum.sort([@private, "7@lid"])
      assert merged.phones == ["52199"]
      assert [%{id: id}] = leaders(org)
      assert id == keep.id
    end
  end
end
