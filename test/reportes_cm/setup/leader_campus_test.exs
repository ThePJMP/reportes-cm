defmodule ReportesCm.Setup.LeaderCampusTest do
  @moduledoc "`leader_campuses` mirrors the leader's campus arrays and cascades with their FKs."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Campus, LeaderCampus}

  setup do
    org = organization!()

    leader =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@c.us"]}, authorize?: false)

    %{org: org, leader: leader}
  end

  defp links(leader) do
    LeaderCampus
    |> Ash.read!(authorize?: false)
    |> Enum.filter(&(&1.leader_id == leader.id))
    |> MapSet.new(&{&1.campus_id, &1.requested})
  end

  test "edit and request_campuses write rows; removing a campus deletes its row", %{
    org: org,
    leader: leader
  } do
    a = campus!(org, %{cm_id: 1, name: "Centro"})
    b = campus!(org, %{cm_id: 2, name: "Norte"})

    leader = Setup.edit_leader!(leader, %{campus_ids: [a.id, b.id]}, authorize?: false)

    leader =
      Setup.request_leader_campuses!(leader, %{requested_campus_ids: [b.id]}, authorize?: false)

    assert links(leader) == MapSet.new([{a.id, false}, {b.id, false}, {b.id, true}])

    leader = Setup.edit_leader!(leader, %{campus_ids: [b.id]}, authorize?: false)
    assert links(leader) == MapSet.new([{b.id, false}, {b.id, true}])
  end

  test "a campus id that does not exist is rejected and rolls the edit back", %{leader: leader} do
    assert_raise Ash.Error.Invalid, fn ->
      Setup.edit_leader!(leader, %{campus_ids: [Ash.UUID.generate()]}, authorize?: false)
    end

    assert links(leader) == MapSet.new()
  end

  test "deleting a campus deletes its rows", %{org: org, leader: leader} do
    a = campus!(org, %{cm_id: 1, name: "Centro"})
    leader = Setup.edit_leader!(leader, %{campus_ids: [a.id]}, authorize?: false)
    Ash.destroy!(a, authorize?: false)
    assert links(leader) == MapSet.new()
    assert Campus |> Ash.read!(authorize?: false) |> Enum.all?(&(&1.id != a.id))
  end
end
