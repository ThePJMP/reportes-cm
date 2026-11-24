defmodule ReportesCm.WhatsApp.Webhook.Message do
  @moduledoc "Text message from a chat, already read from the WAHA event."
  defstruct [:session, :message_id, :chat_id, :sender, :name, :text, :received_at]
end
