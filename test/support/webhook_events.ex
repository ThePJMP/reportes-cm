defmodule ReportesCm.WebhookEvents do
  @moduledoc "Eventos de WAHA firmados, compartidos por los tests del webhook."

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
end
