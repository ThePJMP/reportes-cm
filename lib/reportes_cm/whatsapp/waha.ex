defmodule ReportesCm.WhatsApp.Waha do
  @moduledoc "Cliente de WAHA para contestar en el grupo. Sin reintentos: son de Oban."

  @doc "Responde (citando `reply_to`) en `chat_id`. → `{:ok, body}` | `{:error, reason}`."
  def send_text(org, chat_id, text, reply_to) do
    [
      method: :post,
      url: String.trim_trailing(org.waha_url, "/") <> "/api/sendText",
      headers: [{"x-api-key", org.waha_api_key}],
      json: %{session: org.waha_session, chatId: chat_id, text: text, reply_to: reply_to},
      retry: false
    ]
    |> Keyword.merge(Application.get_env(:reportes_cm, __MODULE__, [])[:req_options] || [])
    |> Req.request()
    |> case do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 -> {:ok, body}
      {:ok, %Req.Response{status: status}} -> {:error, {:http, status}}
      {:error, error} -> {:error, error}
    end
  end
end
