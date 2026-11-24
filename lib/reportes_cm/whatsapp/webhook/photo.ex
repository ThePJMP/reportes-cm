defmodule ReportesCm.WhatsApp.Webhook.Photo do
  @moduledoc "Photo from a chat, already read from the WAHA event (`url` is where WAHA serves it)."
  defstruct [:session, :message_id, :chat_id, :url, :mimetype, :received_at]
end
