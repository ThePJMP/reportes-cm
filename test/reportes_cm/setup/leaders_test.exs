defmodule ReportesCm.Setup.LeadersTest do
  @moduledoc "Characterization of `Leaders` (lookup, attach, merge, authorize) before identifiers move to their own table."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Setup
  alias ReportesCm.Setup.Leader
  alias ReportesCm.Setup.Leaders

  setup do
    {:ok, org: organization!()}
  end

  defp leader!(org, attrs) do
    Setup.request_leader!(Map.merge(%{organization_id: org.id, chat_ids: []}, attrs),
      authorize?: false
    )
  end

  test "find_by_chat matches any of the chat ids, only within the organization", %{org: org} do
    leader = leader!(org, %{chat_ids: ["1@c.us", "9@lid"]})
    other = organization!()

    assert Leaders.find_by_chat(org.id, "9@lid").id == leader.id
    assert Leaders.find_by_chat(org.id, "2@c.us") == nil
    assert Leaders.find_by_chat(other.id, "1@c.us") == nil
  end

  test "find_by_phone: nil phone finds nobody; two leaders cannot share a phone", %{org: org} do
    assert Leaders.find_by_phone(org.id, nil) == nil

    first = leader!(org, %{chat_ids: ["1@c.us"], phones: ["5219981"]})

    assert_raise Ash.Error.Invalid, fn ->
      leader!(org, %{chat_ids: ["2@c.us"], phones: ["5219981"]})
    end

    assert Leaders.find_by_phone(org.id, "5219981").id == first.id
    assert Leaders.find_by_phone(org.id, "000") == nil
  end

  test "attach adds the chat id and phone without repeating", %{org: org} do
    leader = leader!(org, %{chat_ids: ["1@c.us"], phones: ["5219981"]})

    leader = Leaders.attach(leader, "9@lid", "5219981")
    assert leader.chat_ids == ["1@c.us", "9@lid"]
    assert leader.phones == ["5219981"]

    leader = Leaders.attach(leader, "9@lid", nil)
    assert leader.chat_ids == ["1@c.us", "9@lid"]
    assert leader.phones == ["5219981"]
  end

  test "merge moves ids and phones to the target and deletes the source", %{org: org} do
    target = leader!(org, %{chat_ids: ["1@c.us"], phones: ["111"]})
    source = leader!(org, %{chat_ids: ["9@lid"], phones: ["222"]})

    merged = Leaders.merge(source, target)

    assert merged.id == target.id
    assert Enum.sort(merged.chat_ids) == ["1@c.us", "9@lid"]
    assert Enum.sort(merged.phones) == ["111", "222"]
    assert [%{id: id}] = Ash.read!(Leader, authorize?: false)
    assert id == target.id
  end

  test "merging a leader with itself changes nothing", %{org: org} do
    leader = leader!(org, %{chat_ids: ["1@c.us"]})

    assert Leaders.merge(leader, leader).id == leader.id
    assert [_] = Ash.read!(Leader, authorize?: false)
  end

  describe "authorize" do
    test "assigns the requested campuses when the leader has none", %{org: org} do
      campus = campus!(org, %{cm_id: 1, name: "Centro"})
      leader = leader!(org, %{chat_ids: ["1@c.us"]})

      leader =
        Setup.request_leader_campuses!(leader, %{requested_campus_ids: [campus.id]},
          authorize?: false
        )

      authorized = Leaders.authorize(leader)

      assert authorized.status == :authorized
      assert authorized.campus_ids == [campus.id]
    end

    test "keeps the campuses the leader already has", %{org: org} do
      mine = campus!(org, %{cm_id: 1, name: "Centro"})
      asked = campus!(org, %{cm_id: 2, name: "Norte"})
      leader = leader!(org, %{chat_ids: ["1@c.us"]})
      leader = Setup.edit_leader!(leader, %{campus_ids: [mine.id]}, authorize?: false)

      leader =
        Setup.request_leader_campuses!(leader, %{requested_campus_ids: [asked.id]},
          authorize?: false
        )

      assert Leaders.authorize(leader).campus_ids == [mine.id]
    end

    test "restores a revoked leader", %{org: org} do
      leader = leader!(org, %{chat_ids: ["1@c.us"]})
      revoked = Setup.revoke_leader!(leader, authorize?: false)

      assert Leaders.authorize(revoked).status == :authorized
    end
  end

  describe "request" do
    test "creates a pending leader", %{org: org} do
      leader = Leaders.request(org.id, %{chat_ids: ["1@c.us"], name: "Ana", phones: ["111"]})

      assert %{status: :pending, name: "Ana"} = leader
      assert Leaders.find_by_chat(org.id, "1@c.us").id == leader.id
    end

    test "when the chat was registered meanwhile, returns that leader instead of failing", %{
      org: org
    } do
      winner = leader!(org, %{chat_ids: ["1@c.us"]})

      assert Leaders.request(org.id, %{chat_ids: ["1@c.us"]}).id == winner.id
      assert [_] = Ash.read!(Leader, authorize?: false)
    end

    test "a failure that is not a lost race is not hidden", %{org: org} do
      assert_raise Ash.Error.Invalid, fn -> Leaders.request(org.id, %{chat_ids: nil}) end
    end
  end
end
