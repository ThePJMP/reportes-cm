defmodule ReportesCm.WhatsApp.Webhook do
  @moduledoc "Firma HMAC y lectura de los eventos de WAHA. Puro."

  alias ReportesCm.WhatsApp.Webhook.{Message, Photo}

  @doc "HMAC sha512 (hex) del cuerpo crudo con el secreto de la organización."
  def verify(raw_body, signature, secret)
      when is_binary(signature) and is_binary(raw_body) and is_binary(secret) do
    expected = :crypto.mac(:hmac, :sha512, secret, raw_body) |> Base.encode16(case: :lower)

    if Plug.Crypto.secure_compare(expected, String.downcase(signature)),
      do: :ok,
      else: {:error, :invalid_signature}
  end

  def verify(_raw_body, _signature, _secret), do: {:error, :invalid_signature}

  @doc "Un mensaje de texto ajeno → `{:ok, %Message{}}`; todo lo demás → `:ignore`."
  def parse(%{"event" => "message", "session" => session, "payload" => %{} = payload})
      when is_binary(session) do
    with false <- payload["fromMe"] == true,
         body when is_binary(body) <- payload["body"],
         true <- String.trim(body) != "",
         id when is_binary(id) <- payload["id"],
         chat when is_binary(chat) <- payload["from"],
         ts when is_integer(ts) <- payload["timestamp"] do
      {:ok,
       %Message{
         session: session,
         message_id: id,
         chat_id: chat,
         sender: payload["participant"] || chat,
         name: get_in(payload, ["_data", "pushName"]),
         text: body,
         received_at: DateTime.from_unix!(ts)
       }}
    else
      _ -> :ignore
    end
  end

  def parse(_), do: :ignore

  @doc "Una imagen ajena (WAHA debe tener la descarga de medios activa) → `{:ok, %Photo{}}`; todo lo demás → `:ignore`."
  def parse_photo(%{"event" => "message", "session" => session, "payload" => %{} = payload})
      when is_binary(session) do
    with false <- payload["fromMe"] == true,
         true <- payload["hasMedia"] == true,
         %{"url" => url, "mimetype" => "image/" <> _ = mimetype} when is_binary(url) <-
           payload["media"],
         id when is_binary(id) <- payload["id"],
         chat when is_binary(chat) <- payload["from"],
         ts when is_integer(ts) <- payload["timestamp"] do
      {:ok,
       %Photo{
         session: session,
         message_id: id,
         chat_id: chat,
         url: url,
         mimetype: mimetype,
         received_at: DateTime.from_unix!(ts)
       }}
    else
      _ -> :ignore
    end
  end

  def parse_photo(_), do: :ignore
end
