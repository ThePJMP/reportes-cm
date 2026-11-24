defmodule ReportesCm.Setup.LeaderTest do
  @moduledoc "Caracterización de `Leader`: fija lo aceptado y las columnas antes de tocar el modelo."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Setup
  alias ReportesCm.Setup.Leader

  defp accepted(action), do: Leader |> Ash.Resource.Info.action(action) |> Map.fetch!(:accept)

  test "accepted attributes per action" do
    assert Enum.sort(accepted(:request)) == [:chat_ids, :name, :organization_id, :phones]
    assert Enum.sort(accepted(:edit)) == [:campus_ids, :name, :notes]
    assert Enum.sort(accepted(:attach_ids)) == [:chat_ids, :phones]
  end

  test "columns of the leaders table" do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        ReportesCm.Repo,
        "select column_name from information_schema.columns where table_name = 'leaders'"
      )

    assert rows |> List.flatten() |> Enum.sort() ==
             ~w(campus_id campus_ids chat_ids id inserted_at name notes organization_id phones requested_campus_ids status updated_at)
  end

  test "a new leader is pending; authorize and revoke change only the status" do
    org = organization!()

    leader =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@c.us"], name: "Ana"},
        authorize?: false
      )

    assert %{status: :pending, campus_id: nil, phones: []} = leader

    assert %{status: :authorized, name: "Ana"} =
             Setup.authorize_leader!(leader, authorize?: false)

    assert %{status: :revoked} = Setup.revoke_leader!(leader, authorize?: false)
  end
end
