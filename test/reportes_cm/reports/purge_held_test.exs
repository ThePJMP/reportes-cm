defmodule ReportesCm.Reports.PurgeHeldTest do
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Reports.Report
  alias ReportesCm.Reports.Workers.PurgeHeld

  defp report!(org, id, status) do
    Ash.create!(
      Report,
      %{
        organization_id: org.id,
        message_id: id,
        chat_id: "1@c.us",
        text: "x",
        received_at: DateTime.utc_now()
      },
      action: :hold,
      authorize?: false
    )
    |> then(&if status == :received, do: Ash.update!(&1, %{status: :received}), else: &1)
  end

  defp age!(report, days) do
    old = DateTime.add(DateTime.utc_now(), -days * 86_400)

    ReportesCm.Repo.query!("update reports set inserted_at = $1 where id = $2", [
      old,
      Ecto.UUID.dump!(report.id)
    ])
  end

  test "deletes held messages older than 7 days and nothing else" do
    org = organization!()
    old_held = report!(org, "old", :held)
    new_held = report!(org, "new", :held)
    old_done = report!(org, "done", :received)
    for r <- [old_held, old_done], do: age!(r, 8)

    assert :ok = PurgeHeld.perform(%Oban.Job{})

    ids = Report |> Ash.read!(authorize?: false) |> Enum.map(& &1.id)
    assert Enum.sort(ids) == Enum.sort([new_held.id, old_done.id])
  end
end
