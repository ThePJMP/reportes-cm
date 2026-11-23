defmodule ReportesCm.WhatsApp.Waha do
  @moduledoc "Cliente de WAHA para contestar en el grupo. Sin reintentos: son de Oban."

  @doc "Sesiones de WAHA (`GET /api/sessions`) → `{:ok, [nombre]}`. Pide permiso de sesiones en la clave."
  def list_sessions(creds) do
    with {:ok, body} <- get(creds, "/api/sessions") do
      {:ok, for(%{"name" => name} <- List.wrap(body), do: name)}
    end
  end

  @doc """
  Grupos de una sesión (`GET /api/{session}/groups`) → `{:ok, [%{id, name}]}`.
  Tolera las dos formas de WAHA: `id` como texto o como `%{"_serialized" => _}`.
  """
  def list_groups(creds, session) do
    with {:ok, body} <- get(creds, "/api/#{URI.encode_www_form(session)}/groups") do
      groups =
        for g <- List.wrap(body), is_map(g), id = group_id(g["id"]) do
          %{id: id, name: g["subject"] || g["name"] || id}
        end

      {:ok, Enum.sort_by(groups, &String.downcase(&1.name))}
    end
  end

  defp group_id(id) when is_binary(id), do: id
  defp group_id(%{"_serialized" => id}) when is_binary(id), do: id
  defp group_id(_), do: nil

  defp get(%{waha_url: url, waha_api_key: key}, path) do
    [
      method: :get,
      url: String.trim_trailing(url, "/") <> path,
      headers: [{"x-api-key", key}],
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
