defmodule ReportesCm.Setup.CampusPolicyTest do
  @moduledoc "Campus scope on Campus and Leader: admin sees everything, the rest only their `campus_ids`."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Accounts.User
  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Campus, Leader}

  setup do
    org = organization!()
    [a, b, c] = for n <- 1..3, do: campus!(org, %{cm_id: n, name: "C#{n}"})

    leader = fn name, ids ->
      l = Setup.request_leader!(%{organization_id: org.id, name: name}, authorize?: false)
      Setup.edit_leader!(l, %{campus_ids: ids}, authorize?: false)
    end

    %{
      campuses: [a, b, c],
      leaders: [leader.("LA", [a.id]), leader.("LB", [b.id, c.id]), leader.("LC", [c.id])]
    }
  end

  defp user(role, campus_ids, active \\ true),
    do: %User{id: Ash.UUID.generate(), role: role, campus_ids: campus_ids, active: active}

  defp names(resource, actor),
    do: resource |> Ash.read!(actor: actor) |> Enum.map(& &1.name) |> Enum.sort()

  test "admin reads every campus and leader" do
    admin = user(:admin, [])
    assert names(Campus, admin) == ["C1", "C2", "C3"]
    assert names(Leader, admin) == ["LA", "LB", "LC"]
  end

  test "viewer with two campuses reads exactly those, and leaders that overlap them",
       %{campuses: [a, b, _]} do
    viewer = user(:viewer, [a.id, b.id])
    assert names(Campus, viewer) == ["C1", "C2"]
    assert names(Leader, viewer) == ["LA", "LB"]
  end

  test "viewer with campus_ids: [] reads nothing" do
    viewer = user(:viewer, [])
    assert names(Campus, viewer) == []
    assert names(Leader, viewer) == []
  end

  test "an inactive user reads nothing, even as admin", %{campuses: [a | _]} do
    for actor <- [user(:admin, [], false), user(:viewer, [a.id], false)] do
      assert {:ok, []} = Ash.read(Campus, actor: actor)
      assert {:ok, []} = Ash.read(Leader, actor: actor)
    end
  end

  test "a nil actor with authorization on reads nothing (reads filter, they do not raise)" do
    assert {:ok, []} = Ash.read(Campus, actor: nil, authorize?: true)
    assert {:ok, []} = Ash.read(Leader, actor: nil, authorize?: true)
  end

  test "authorize?: false keeps reading everything" do
    assert length(Ash.read!(Campus, authorize?: false)) == 3
    assert length(Ash.read!(Leader, authorize?: false)) == 3
  end

  test "writes: admin may edit and authorize a leader, viewer may not", %{
    campuses: [a | _],
    leaders: [la | _]
  } do
    viewer = user(:viewer, [a.id])

    assert {:error, %Ash.Error.Forbidden{}} =
             Setup.edit_leader(la, %{name: "X"}, actor: viewer)

    assert {:error, %Ash.Error.Forbidden{}} = Setup.authorize_leader(la, actor: viewer)

    # Persisted: authorizing leaves a LeaderEvent whose actor is a foreign key to users.
    admin = ReportesCm.Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    assert {:ok, %{name: "X"}} = Setup.edit_leader(la, %{name: "X"}, actor: admin)
    assert {:ok, %{status: :authorized}} = Setup.authorize_leader(la, actor: admin)
  end
end
