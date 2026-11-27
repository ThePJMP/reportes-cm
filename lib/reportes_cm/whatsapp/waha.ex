defmodule ReportesCm.WhatsApp.Waha do
  @moduledoc "WAHA client for replying in the group. No retries: those belong to Oban."

  @doc "WAHA sessions (`GET /api/sessions`) → `{:ok, [name]}`. Needs sessions permission on the key."
  def list_sessions(creds) do
    with {:ok, body} <- get(creds, "/api/sessions") do
      {:ok, for(%{"name" => name} <- List.wrap(body), do: name)}
    end
  end

  @doc """
  **Current** groups of a session → `{:ok, [%{id, name}]}`. Names come from
  `chats/overview` (in NOWEB `GET /groups` has no names) and are cross-checked with
  `GET /groups`, the live list: the chat store keeps groups you have already
  left or been removed from.
  """
  def list_groups(creds, session) do
    base = "/api/#{URI.encode_www_form(session)}"

    with {:ok, live} <- get(creds, base <> "/groups"),
         {:ok, chats} <- get(creds, base <> "/chats/overview?limit=200") do
      live_ids = live_ids(live)

      groups =
        for g <- List.wrap(chats),
            is_map(g),
            id = group_id(g["id"]),
            String.ends_with?(id, "@g.us"),
            MapSet.member?(live_ids, id) do
          %{id: id, name: g["name"] || g["subject"] || id}
        end

      {:ok, Enum.sort_by(groups, &String.downcase(&1.name))}
    end
  end

  # NOWEB answers a `%{id => info}` map; other engines, a list.
  defp live_ids(live) when is_map(live), do: live |> Map.keys() |> MapSet.new()

  defp live_ids(live) when is_list(live),
    do: for(g <- live, is_map(g), id = group_id(g["id"]), into: MapSet.new(), do: id)

  defp live_ids(_), do: MapSet.new()

  defp group_id(id) when is_binary(id), do: id
  defp group_id(%{"_serialized" => id}) when is_binary(id), do: id
  defp group_id(_), do: nil

  @doc """
  Phone (digits only) of a private chat. `@c.us` already carries it; `@lid` is an
  anonymous id and WAHA resolves it at `GET /lids/{lid}`. → `{:ok, "5219981234567"}` | `:error`.
  """
  def phone(org, chat_id) when is_binary(chat_id) do
    case String.split(chat_id, "@") do
      [digits, "c.us"] ->
        {:ok, digits}

      [_, "lid"] ->
        creds = %{waha_url: org.waha_url, waha_api_key: org.waha_api_key}

        path =
          "/api/#{URI.encode_www_form(org.waha_session)}/lids/#{URI.encode_www_form(chat_id)}"

        with {:ok, %{"pn" => pn}} when is_binary(pn) <- get(creds, path),
             [digits, "c.us"] <- String.split(pn, "@") do
          {:ok, digits}
        else
          _ -> :error
        end

      _ ->
        :error
    end
  end

  defp get(creds, path), do: call(creds, :get, path, [])

  defp call(%{waha_url: url, waha_api_key: key}, method, path, extra) do
    [
      method: method,
      url: String.trim_trailing(url, "/") <> path,
      headers: [{"x-api-key", key}],
      retry: false
    ]
    |> Keyword.merge(extra)
    |> Keyword.merge(Application.get_env(:reportes_cm, __MODULE__, [])[:req_options] || [])
    |> ReportesCm.Demo.Mode.request()
    |> case do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 -> {:ok, body}
      {:ok, %Req.Response{status: status, body: body}} -> {:error, {:http, status, message(body)}}
      {:error, error} -> {:error, error}
    end
  end

  defp message(%{"message" => m}) when is_binary(m), do: m
  defp message(_), do: nil

  @doc """
  Registers the webhook to `url` on the session (`message` event, HMAC signature with
  `secret`). Keeps the rest of the configuration and the other webhooks.
  **WAHA restarts the session when its configuration changes.** Needs session-control
  permission on the key.
  """
  def configure_webhook(%{waha_session: session} = org, url, secret) do
    path = "/api/sessions/#{URI.encode_www_form(session)}"
    creds = %{waha_url: org.waha_url, waha_api_key: org.waha_api_key}

    with {:ok, %{"config" => config}} <- get(creds, path) do
      ours = %{"url" => url, "events" => ["message"], "hmac" => %{"key" => secret}}
      current = config["webhooks"] || []

      # Already the same: left alone (the PUT restarts the session and needs more permissions).
      if Enum.any?(current, &same_webhook?(&1, url, secret)) do
        {:ok, :unchanged}
      else
        others = for w <- current, w["url"] != url, do: w
        config = Map.put(config || %{}, "webhooks", [ours | others])
        call(creds, :put, path, json: %{"name" => session, "config" => config})
      end
    end
  end

  defp same_webhook?(w, url, secret),
    do:
      w["url"] == url and "message" in List.wrap(w["events"]) and
        get_in(w, ["hmac", "key"]) == secret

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
    |> ReportesCm.Demo.Mode.request()
    |> case do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 -> {:ok, body}
      {:ok, %Req.Response{status: status}} -> {:error, {:http, status}}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Downloads a file WAHA already has (`media.url`). The URL carries the host WAHA sees
  internally; only its path is used against `waha_url`. → `{:ok, binary}` | `{:error, reason}`.
  """
  def download(org, url) do
    path = URI.parse(url).path || ""

    case call(org, :get, path, decode_body: false) do
      {:ok, body} when is_binary(body) -> {:ok, body}
      {:ok, _} -> {:error, :unexpected_body}
      error -> error
    end
  end

  @doc "Sends an image (with caption) to `chat_id`. → `{:ok, body}` | `{:error, reason}`."
  def send_image(org, chat_id, data, mimetype, caption) do
    json = %{
      session: org.waha_session,
      chatId: chat_id,
      caption: caption,
      file: %{mimetype: mimetype, filename: "foto", data: Base.encode64(data)}
    }

    call(org, :post, "/api/sendImage", json: json)
  end
end
