defmodule ReportesCm.Setup.Leader.SyncCampuses do
  @moduledoc """
  Keeps `leader_campuses` equal to the leader's `campus_ids` / `requested_campus_ids` arrays
  (which stay the source of truth until the arrays are dropped). Unlike identifiers, campuses
  can be removed, so rows no longer in the arrays are deleted.
  """
  use Ash.Resource.Change
  require Ash.Query

  alias ReportesCm.Setup.LeaderCampus

  @impl true
  def change(changeset, _opts, _ctx) do
    Ash.Changeset.after_action(changeset, fn _changeset, leader ->
      wanted =
        MapSet.new(
          Enum.map(leader.campus_ids, &{&1, false}) ++
            Enum.map(leader.requested_campus_ids, &{&1, true})
        )

      have =
        LeaderCampus
        |> Ash.Query.filter(leader_id == ^leader.id)
        |> Ash.read!(authorize?: false)

      stale = Enum.reject(have, &MapSet.member?(wanted, {&1.campus_id, &1.requested}))
      kept = MapSet.new(have, &{&1.campus_id, &1.requested})

      inputs =
        for {campus_id, requested} = k <- wanted, not MapSet.member?(kept, k) do
          %{leader_id: leader.id, campus_id: campus_id, requested: requested}
        end

      with %{status: :success} <-
             Ash.bulk_destroy(stale, :destroy, %{}, authorize?: false, return_errors?: true),
           %{status: :success} <-
             Ash.bulk_create(inputs, LeaderCampus, :add,
               authorize?: false,
               return_errors?: true,
               stop_on_error?: true
             ) do
        {:ok, leader}
      else
        %{errors: errors} -> {:error, errors}
      end
    end)
  end
end
