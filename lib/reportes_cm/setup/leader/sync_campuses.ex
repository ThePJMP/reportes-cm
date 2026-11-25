defmodule ReportesCm.Setup.Leader.SyncCampuses do
  @moduledoc """
  Makes `leader_campuses` match the `campus_ids` / `requested_campus_ids` arguments that were
  given (an omitted argument leaves its rows alone). Unlike identifiers, campuses can be
  removed, so rows no longer in the list are deleted. An unknown campus id violates the FK
  and the whole action is rolled back.
  """
  use Ash.Resource.Change
  require Ash.Query

  alias ReportesCm.Setup.LeaderCampus

  @impl true
  def change(changeset, _opts, _ctx) do
    Ash.Changeset.after_action(changeset, fn changeset, leader ->
      Enum.reduce_while([campus_ids: false, requested_campus_ids: true], {:ok, leader}, fn
        {arg, requested}, acc ->
          case Ash.Changeset.get_argument(changeset, arg) do
            nil -> {:cont, acc}
            ids -> replace(leader, ids, requested) |> continue(acc)
          end
      end)
    end)
  end

  defp continue(:ok, acc), do: {:cont, acc}
  defp continue({:error, _} = error, _acc), do: {:halt, error}

  defp replace(leader, ids, requested) do
    wanted = MapSet.new(ids)

    have =
      LeaderCampus
      |> Ash.Query.filter(leader_id == ^leader.id and requested == ^requested)
      |> Ash.read!(authorize?: false)

    stale = Enum.reject(have, &MapSet.member?(wanted, &1.campus_id))
    kept = MapSet.new(have, & &1.campus_id)

    inputs =
      for campus_id <- wanted, not MapSet.member?(kept, campus_id) do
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
      :ok
    else
      %{errors: errors} -> {:error, errors}
    end
  end
end
