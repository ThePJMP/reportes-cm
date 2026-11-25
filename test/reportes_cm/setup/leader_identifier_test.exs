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

  setup do
    org = organization!()
    mk = &Setup.request_leader!(%{organization_id: org.id, chat_ids: [&1]}, authorize?: false)
    {:ok, org: org, a: mk.("1@c.us"), b: mk.("2@c.us")}
  end

  test "an identifier belongs to one leader per organization", %{org: org, a: a, b: b} do
    assert {:ok, _} = add(org, a, :chat, "1@c.us")
    assert {:error, %Ash.Error.Invalid{}} = add(org, b, :chat, "1@c.us")
  end

  test "same value as chat and as phone are different identifiers", %{org: org, a: a, b: b} do
    assert {:ok, _} = add(org, a, :chat, "555")
    assert {:ok, _} = add(org, b, :phone, "555")
  end

  test "deleting a leader deletes its identifiers", %{org: org, a: a} do
    {:ok, _} = add(org, a, :phone, "555")
    Ash.destroy!(a, authorize?: false)
    assert Ash.read!(LeaderIdentifier, authorize?: false) == []
  end
end
