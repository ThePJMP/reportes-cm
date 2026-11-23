defmodule ReportesCmWeb.WahaWebhookController do
  use ReportesCmWeb, :controller

  alias ReportesCm.{Reports, Setup}
  alias ReportesCm.WhatsApp.Webhook

  # 401 solo si la firma falla; todo lo demás se confirma con 200 para que WAHA no reintente.
  def create(conn, params) do
    with {:ok, org} <- find_org(params),
         :ok <-
           Webhook.verify(
             conn.assigns[:raw_body],
             List.first(get_req_header(conn, "x-webhook-hmac")),
             org.waha_webhook_secret
           ) do
      store(org, params)
      send_resp(conn, 200, "ok")
    else
      {:error, :invalid_signature} -> send_resp(conn, 401, "invalid signature")
      :unknown_session -> send_resp(conn, 200, "ignored")
    end
  end

  defp find_org(%{"session" => session}) when is_binary(session) do
    case Setup.get_organization_by_session(session, authorize?: false, not_found_error?: false) do
      {:ok, %{} = org} -> {:ok, org}
      _ -> :unknown_session
    end
  end

  defp find_org(_), do: :unknown_session

  # Solo lo que viene del grupo de reportes configurado se guarda.
  defp store(org, params) do
    with {:ok, %{chat_id: chat_id} = message} <- Webhook.parse(params),
         true <- chat_id == org.report_chat_id do
      Reports.receive_message(org, message)
    end
  end
end
