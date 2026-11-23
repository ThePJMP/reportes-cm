defmodule ReportesCm.WhatsApp.Webhook.Message do
  @moduledoc "Mensaje de texto de un chat, ya leído del evento de WAHA."
  defstruct [:session, :message_id, :chat_id, :sender, :name, :text, :received_at]
end
