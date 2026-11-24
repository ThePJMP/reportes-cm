defmodule ReportesCm.WhatsApp.WebhookTest do
  @moduledoc """
  T3 (parte pura) — Firma HMAC y lectura de eventos de WAHA.

  Formato de WAHA para un mensaje de grupo: `payload.from` es el grupo
  (`...@g.us`) y `payload.participant` quien lo mandó. En una foto, `body`
  trae el pie de foto (caption).
  """
  use ExUnit.Case, async: true

  alias ReportesCm.WhatsApp.Webhook
  alias ReportesCm.WhatsApp.Webhook.Message

  @secret "webhook-secret"
  @group "120363000000000001@g.us"

  def event(overrides \\ %{}) do
    payload =
      Map.merge(
        %{
          "id" => "false_#{@group}_3EB0ABC_5219981234567@c.us",
          "timestamp" => 1_763_694_000,
          "from" => @group,
          "fromMe" => false,
          "participant" => "5219981234567@c.us",
          "body" =>
            "Reporte de Asistencia CJ 518\n\n2 líderes\n6 jóvenes\n3 invitados\n\n11 en total",
          "hasMedia" => false
        },
        Map.get(overrides, "payload", %{})
      )

    Map.merge(
      %{"event" => "message", "session" => "neftali", "payload" => payload},
      Map.delete(overrides, "payload")
    )
  end

  def sign(body, secret \\ @secret),
    do: :crypto.mac(:hmac, :sha512, secret, body) |> Base.encode16(case: :lower)

  describe "verify/3" do
    test "accepts a correct sha512 HMAC of the raw body" do
      body = Jason.encode!(event())
      assert :ok = Webhook.verify(body, sign(body), @secret)
    end

    test "accepts the signature in upper case" do
      body = Jason.encode!(event())
      assert :ok = Webhook.verify(body, String.upcase(sign(body)), @secret)
    end

    test "rejects a wrong secret, a tampered body or a missing signature" do
      body = Jason.encode!(event())

      assert {:error, :invalid_signature} = Webhook.verify(body, sign(body, "otro"), @secret)
      assert {:error, :invalid_signature} = Webhook.verify(body, sign(body), nil)
      assert {:error, :invalid_signature} = Webhook.verify(body <> " ", sign(body), @secret)
      assert {:error, :invalid_signature} = Webhook.verify(body, nil, @secret)
    end
  end

  describe "parse/1" do
    test "a group text message becomes a Message" do
      assert {:ok, %Message{} = msg} = Webhook.parse(event())

      assert msg.session == "neftali"
      assert msg.message_id == "false_#{@group}_3EB0ABC_5219981234567@c.us"
      assert msg.chat_id == @group
      assert msg.sender == "5219981234567@c.us"
      assert msg.text =~ "CJ 518"
      assert msg.received_at == DateTime.from_unix!(1_763_694_000)
    end

    test "a photo with the report in its caption is read too" do
      assert {:ok, %Message{text: "Reporte CJ 94\n2 líderes\n2 jóvenes\nTotal: 4"}} =
               Webhook.parse(
                 event(%{
                   "payload" => %{
                     "hasMedia" => true,
                     "body" => "Reporte CJ 94\n2 líderes\n2 jóvenes\nTotal: 4"
                   }
                 })
               )
    end

    test "ignores the bot's own messages" do
      assert :ignore = Webhook.parse(event(%{"payload" => %{"fromMe" => true}}))
    end

    test "reads an image from a private chat as a photo" do
      ev =
        event(%{
          "payload" => %{
            "from" => "5219981234567@c.us",
            "hasMedia" => true,
            "body" => "",
            "media" => %{"url" => "http://waha:3000/api/files/a.jpg", "mimetype" => "image/jpeg"}
          }
        })

      assert {:ok,
              %Webhook.Photo{url: "http://waha:3000/api/files/a.jpg", mimetype: "image/jpeg"}} =
               Webhook.parse_photo(ev)

      assert :ignore = Webhook.parse_photo(event())

      assert :ignore =
               Webhook.parse_photo(
                 event(%{
                   "payload" => %{
                     "hasMedia" => true,
                     "media" => %{"url" => "http://x/a.pdf", "mimetype" => "application/pdf"}
                   }
                 })
               )
    end

    test "ignores media without text, empty text and other event types" do
      assert :ignore = Webhook.parse(event(%{"payload" => %{"hasMedia" => true, "body" => ""}}))
      assert :ignore = Webhook.parse(event(%{"payload" => %{"body" => "   "}}))
      assert :ignore = Webhook.parse(event(%{"event" => "message.ack"}))
      assert :ignore = Webhook.parse(event(%{"event" => "session.status"}))
    end

    test "garbage is ignored, not a crash" do
      assert :ignore = Webhook.parse(%{"foo" => "bar"})
      assert :ignore = Webhook.parse(nil)
    end
  end
end
