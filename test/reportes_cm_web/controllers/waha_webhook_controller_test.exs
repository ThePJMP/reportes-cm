defmodule ReportesCmWeb.WahaWebhookControllerTest do
  @moduledoc """
  T3 (HTTP) — `POST /webhooks/waha`.

  La organización se encuentra por `session`; la firma se verifica con el
  secreto de esa organización sobre el cuerpo **crudo**. Solo se guarda lo
  que viene del grupo de reportes configurado: lo demás se descarta sin
  escribir nada.
  """
  use ReportesCmWeb.ConnCase, async: true
  use Oban.Testing, repo: ReportesCm.Repo
  require Ash.Query

  import ReportesCm.SetupFixtures

  alias ReportesCm.Reports.Report
  alias ReportesCm.Reports.Workers.ParseReport
  alias ReportesCm.WhatsApp.WebhookTest, as: Events

  setup do
    org = organization!()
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

  defp event_for(org, opts \\ []) do
    Events.event(%{
      "session" => org.waha_session,
      "payload" => %{"from" => Keyword.get(opts, :chat, org.report_chat_id)}
    })
  end

  defp reports(org),
    do: Report |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)

  test "a report from the configured group is stored and queued for parsing", %{
    conn: conn,
    org: org
  } do
    conn = deliver(conn, event_for(org))
    assert response(conn, 200)

    assert [report] = reports(org)
    assert report.status == :received
    assert report.chat_id == org.report_chat_id
    assert report.sender == "5219981234567@c.us"
    assert report.text =~ "CJ 518"

    assert_enqueued(worker: ParseReport, args: %{"report_id" => report.id})
  end

  test "the same message delivered twice is stored once", %{conn: conn, org: org} do
    event = event_for(org)
    deliver(conn, event)
    deliver(build_conn(), event)

    assert [report] = reports(org)
    assert [_one] = all_enqueued(worker: ParseReport, args: %{"report_id" => report.id})
  end

  test "messages from any other chat are discarded without storing them", %{conn: conn, org: org} do
    conn = deliver(conn, event_for(org, chat: "5219980000000@c.us"))

    assert response(conn, 200)
    assert reports(org) == []
    refute_enqueued(worker: ParseReport)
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
end
