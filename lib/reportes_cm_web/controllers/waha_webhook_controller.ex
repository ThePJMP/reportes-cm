defmodule ReportesCmWeb.WahaWebhookController do
  use ReportesCmWeb, :controller

  alias ReportesCm.{Reports, Setup}
  alias ReportesCm.Reports.FirstContact
  alias ReportesCm.Setup.{Leader, Leaders}
  alias ReportesCm.WhatsApp.{Waha, Webhook}

  # 401 only if the signature fails; everything else is acknowledged with 200 so WAHA doesn't retry.
  def create(conn, params) do
    if ReportesCm.Demo.Mode.enabled?(),
      do: send_resp(conn, 404, "Not found"),
      else: handle(conn, params)
  end

  defp handle(conn, params) do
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

  # Private chats only (groups are not read). Anyone not authorized stays pending.
  defp store(org, params) do
    store_text(org, params)
    store_photo(org, params)
  end

  defp store_text(org, params) do
    with {:ok, %{chat_id: chat_id} = message} <- Webhook.parse(params),
         false <- String.ends_with?(chat_id, "@g.us") do
      case leader(org, message) do
        %{status: :authorized} ->
          # A "yes" to a pending confirmation is consumed; with none pending the normal flow continues.
          if Reports.confirm_pending(org, message) == :none,
            do: Reports.receive_message(org, message)

        %{status: :pending} = leader ->
          FirstContact.handle(org, leader, message)

        _ ->
          :ok
      end
    end
  end

  # Photos only count if sent by an already-authorized leader; a photo never triggers an authorization request.
  defp store_photo(org, params) do
    with {:ok, %{chat_id: chat_id} = photo} <- Webhook.parse_photo(params),
         false <- String.ends_with?(chat_id, "@g.us"),
         %{status: :authorized} <- Leaders.find_by_chat(org.id, chat_id) do
      Reports.receive_photo(org, photo)
    end
  end

  defp phone(org, chat_id) do
    case Waha.phone(org, chat_id) do
      {:ok, phone} -> phone
      :error -> nil
    end
  end

  # 1) known id; 2) same phone as someone already registered: the id is added whatever their
  # status (a revoked leader stays revoked). Deliberate: people switch between @c.us and @lid
  # all the time, and a recycled number can only send reports, which still go through review.
  # 3) first time: stays pending (`FirstContact` stores their message and replies).
  defp leader(org, message) do
    case Leaders.find_by_chat(org.id, message.chat_id) do
      %Leader{} = leader ->
        leader

      nil ->
        phone = phone(org, message.chat_id)

        case Leaders.find_by_phone(org.id, phone) do
          %Leader{} = leader ->
            Leaders.attach(leader, message.chat_id, phone)

          nil ->
            Leaders.request(org.id, %{
              chat_ids: [message.chat_id],
              name: message.name,
              phones: List.wrap(phone)
            })
        end
    end
  end
end
