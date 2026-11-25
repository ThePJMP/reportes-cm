defmodule ReportesCm.Setup.LeaderTest do
  @moduledoc "Characterization of `Leader`: pins accepted attributes and columns before the model changes."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Setup
  alias ReportesCm.Setup.Leader

  defp accepted(action), do: Leader |> Ash.Resource.Info.action(action) |> Map.fetch!(:accept)

  test "accepted attributes per action" do
    assert Enum.sort(accepted(:request)) == [:name, :organization_id]
    assert Enum.sort(accepted(:edit)) == [:name, :notes]
    assert accepted(:attach_ids) == []
  end

  test "ids, phones and campuses are arguments, stored in their own tables" do
    args = fn action ->
      Leader |> Ash.Resource.Info.action(action) |> Map.fetch!(:arguments) |> Enum.map(& &1.name)
    end

    assert Enum.sort(args.(:request)) == [:chat_ids, :phones]
    assert Enum.sort(args.(:attach_ids)) == [:chat_ids, :phones]
    assert args.(:edit) == [:campus_ids]
    assert args.(:request_campuses) == [:requested_campus_ids]
  end

  test "columns of the leaders table" do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        ReportesCm.Repo,
        "select column_name from information_schema.columns where table_name = 'leaders'"
      )

    assert rows |> List.flatten() |> Enum.sort() ==
             ~w(id inserted_at name notes organization_id status updated_at)
  end

  test "a new leader is pending; authorize and revoke change only the status" do
    org = organization!()

    leader =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@c.us"], name: "Ana"},
        authorize?: false
      )

    assert %{status: :pending, campus_ids: [], phones: []} = leader

    assert %{status: :authorized, name: "Ana"} =
             Setup.authorize_leader!(leader, authorize?: false)

    assert %{status: :revoked} = Setup.revoke_leader!(leader, authorize?: false)
  end
end
