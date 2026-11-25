defmodule ReportesCm.Setup.LeaderIdentifierTest do
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Setup
  alias ReportesCm.Setup.LeaderIdentifier

  defp add(org, leader, kind, value) do
    LeaderIdentifier
    |> Ash.Changeset.for_create(:add, %{
      organization_id: org.id,
      leader_id: leader.id,
      kind: kind,
      value: value
    })
    |> Ash.create(authorize?: false)
  end

  defp identifiers(leader) do
    LeaderIdentifier
    |> Ash.read!(authorize?: false)
    |> Enum.filter(&(&1.leader_id == leader.id))
    |> MapSet.new(&{&1.kind, &1.value})
  end

  setup do
    org = organization!()
    mk = &Setup.request_leader!(%{organization_id: org.id, chat_ids: [&1]}, authorize?: false)
    {:ok, org: org, a: mk.("1@c.us"), b: mk.("2@c.us")}
  end

  test "an identifier belongs to one leader per organization", %{org: org, a: a, b: b} do
    assert {:error, %Ash.Error.Invalid{}} = add(org, b, :chat, "1@c.us")
    assert {:ok, _} = add(org, a, :chat, "extra@c.us")
  end

  test "same value as chat and as phone are different identifiers", %{org: org, a: a, b: b} do
    assert {:ok, _} = add(org, a, :chat, "555")
    assert {:ok, _} = add(org, b, :phone, "555")
  end

  test "deleting a leader deletes its identifiers", %{org: org, a: a} do
    {:ok, _} = add(org, a, :phone, "555")
    Ash.destroy!(a, authorize?: false)
    assert identifiers(a) == MapSet.new()
  end

  describe "kept in sync by the leader actions" do
    test "request and attach add chats and phones without repeating", %{org: org} do
      leader =
        Setup.request_leader!(
          %{organization_id: org.id, chat_ids: ["7@c.us"], phones: ["777"]},
          authorize?: false
        )

      assert identifiers(leader) == MapSet.new([{:chat, "7@c.us"}, {:phone, "777"}])

      leader =
        Setup.attach_leader_ids!(
          leader,
          %{chat_ids: ["7@c.us", "7@lid"], phones: ["777"]},
          authorize?: false
        )

      assert identifiers(leader) ==
               MapSet.new([{:chat, "7@c.us"}, {:chat, "7@lid"}, {:phone, "777"}])
    end

    test "an identifier of another leader is refused and nothing is saved", %{org: org, a: a} do
      other =
        Setup.request_leader!(%{organization_id: org.id, chat_ids: ["8@c.us"]}, authorize?: false)

      assert_raise Ash.Error.Invalid, fn ->
        Setup.attach_leader_ids!(other, %{chat_ids: ["8@c.us", a_chat(a)]}, authorize?: false)
      end

      assert identifiers(other) == MapSet.new([{:chat, "8@c.us"}])
      assert Ash.reload!(other, authorize?: false).chat_ids == ["8@c.us"]
    end

    test "merge moves the identifiers to the target", %{org: org, a: a, b: b} do
      merged = ReportesCm.Setup.Leaders.merge(a, b)

      assert merged.id == b.id
      assert identifiers(merged) == MapSet.new([{:chat, "1@c.us"}, {:chat, "2@c.us"}])
      _ = org
    end
  end

  defp a_chat(a), do: hd(a.chat_ids)
end
