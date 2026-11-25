defmodule ReportesCm.Setup.LeaderEventTest do
  @moduledoc "Audit trail: authorize, revoke, merge and the bot's phone join leave an event."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Leader, LeaderEvent, Leaders}

  setup do
    org = organization!()
    %{org: org, admin: ReportesCm.Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")}
  end

  defp leader!(org, chat, attrs \\ %{}) do
    Setup.request_leader!(
      Map.merge(%{organization_id: org.id, chat_ids: [chat]}, attrs),
      authorize?: false
    )
  end

  defp events(leader) do
    LeaderEvent
    |> Ash.read!(authorize?: false)
    |> Enum.filter(&(&1.leader_id == leader.id))
    |> Enum.sort_by(& &1.inserted_at, {:asc, DateTime})
  end

  test "authorize and revoke record who did it, and the last event is on the leader", %{
    org: org,
    admin: admin
  } do
    leader = leader!(org, "1@c.us")

    Leaders.authorize(leader, admin)
    Leaders.revoke(leader, admin)

    assert [%{action: :authorized, actor_id: id}, %{action: :revoked, actor_id: id}] =
             events(leader)

    assert id == admin.id
    assert %{last_event_action: :revoked} = Ash.get!(Leader, leader.id, authorize?: false)
  end

  test "the event is written by the action itself, not only by Leaders", %{
    org: org,
    admin: admin
  } do
    leader = leader!(org, "1@c.us")

    Setup.authorize_leader!(leader, actor: admin, authorize?: false)

    assert [%{action: :authorized, actor_id: id}] = events(leader)
    assert id == admin.id
  end

  test "merge is recorded on the target with who was absorbed", %{org: org, admin: admin} do
    source = leader!(org, "1@c.us", %{name: "Ana", phones: ["5211"]})
    target = leader!(org, "2@c.us")

    Leaders.merge(source, target, admin)

    assert [%{action: :merged, actor_id: id, detail: detail}] = events(target)
    assert id == admin.id
    assert %{"name" => "Ana", "chat_ids" => ["1@c.us"], "phones" => ["5211"]} = detail
  end

  test "joining by phone is recorded without actor", %{org: org} do
    leader = leader!(org, "1@c.us", %{phones: ["5211"]})

    Leaders.attach(leader, "9@lid", "5211")

    assert [%{action: :auto_attached, actor_id: nil, detail: %{"chat_id" => "9@lid"}}] =
             events(leader)
  end

  test "deleting the admin keeps the event, deleting the leader removes it", %{
    org: org,
    admin: admin
  } do
    leader = leader!(org, "1@c.us")
    Leaders.authorize(leader, admin)

    # Users have no destroy action; the FK is what is under test.
    Ecto.Adapters.SQL.query!(ReportesCm.Repo, "delete from users where id = $1", [
      Ecto.UUID.dump!(admin.id)
    ])

    assert [%{actor_id: nil}] = events(leader)

    Ash.destroy!(leader, authorize?: false)
    assert events(leader) == []
  end
end
