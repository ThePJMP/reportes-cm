defmodule ReportesCmWeb.WahaWebhookController do
  use ReportesCmWeb, :controller

  alias ReportesCm.{Reports, Setup}
  alias ReportesCm.Reports.FirstContact
  alias ReportesCm.Setup.{Leader, Leaders}
  alias ReportesCm.WhatsApp.{Waha, Webhook}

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

  # Solo privados (los grupos no se leen). Quien no está autorizado queda pendiente.
  defp store(org, params) do
    store_text(org, params)
    store_photo(org, params)
  end

  defp store_text(org, params) do
    with {:ok, %{chat_id: chat_id} = message} <- Webhook.parse(params),
         false <- String.ends_with?(chat_id, "@g.us") do
      case leader(org, message) do
        %{status: :authorized} ->
          # «sí» a una confirmación pendiente se consume; sin pendiente sigue el flujo normal.
          if Reports.confirm_pending(org, message) == :none,
            do: Reports.receive_message(org, message)

        %{status: :pending} = leader ->
          FirstContact.handle(org, leader, message)

        _ ->
          :ok
      end
    end
  end

  # Las fotos solo cuentan si las manda un líder ya autorizado; no se le pide autorización por una foto.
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

  # 1) id conocido; 2) mismo teléfono que alguien ya registrado (se suma el id);
  # 3) primera vez: queda pendiente (`FirstContact` guarda su mensaje y le contesta).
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
            Setup.request_leader!(
              %{
                organization_id: org.id,
                chat_ids: [message.chat_id],
                name: message.name,
                phones: List.wrap(phone)
              },
              authorize?: false
            )
        end
    end
  end
end
