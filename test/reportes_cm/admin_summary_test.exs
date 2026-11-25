defmodule ReportesCm.AdminSummaryTest do
  @moduledoc "Characterization of the admin counters before WhatsApp becomes optional."
  use ReportesCm.DataCase, async: false

  alias ReportesCm.{AdminSummary, Reports, SetupFixtures}
  alias ReportesCm.WhatsApp.Webhook.Message

  test "counts and activity are zero on an empty install" do
    assert %{leaders: 0, review: 0, failed: 0} = AdminSummary.counts()
    assert %{week: 0, recent: []} = AdminSummary.activity()
  end

  test "a received report shows up in the week's activity" do
    org = SetupFixtures.organization!()

    {:ok, _} =
      Reports.receive_message(org, %Message{
        message_id: "m1",
        chat_id: "5215500000001@c.us",
        sender: "x",
        text: "Reporte",
        received_at: DateTime.utc_now()
      })

    assert %{week: 1, recent: [{%{message_id: "m1"}, nil}]} = AdminSummary.activity()
  end
end
