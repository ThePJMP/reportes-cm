defmodule ReportesCm.WhatsApp.Webhook.Photo do
  @moduledoc "Foto de un chat, ya leída del evento de WAHA (`url` es donde WAHA la sirve)."
  defstruct [:session, :message_id, :chat_id, :url, :mimetype, :received_at]
end
