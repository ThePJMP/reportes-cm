defmodule ReportesCm.WhatsApp.Webhook.Message do
  @moduledoc "Mensaje de texto de un grupo, ya leído del evento de WAHA."
  defstruct [:session, :message_id, :chat_id, :sender, :text, :received_at]
end
