defmodule ReportesCm.Setup.Leader.SyncIdentifiers do
  @moduledoc """
  Writes the `chat_ids` and `phones` arguments to `leader_identifiers`. Only adds: an
  identifier that already belongs to another leader violates the unique index and the
  whole action is rolled back.
  """
  use Ash.Resource.Change
  require Ash.Query

  alias ReportesCm.Setup.LeaderIdentifier

  @impl true
  def change(changeset, _opts, _ctx) do
    Ash.Changeset.after_action(changeset, fn changeset, leader ->
      wanted =
        Enum.map(Ash.Changeset.get_argument(changeset, :chat_ids) || [], &{:chat, &1}) ++
          Enum.map(Ash.Changeset.get_argument(changeset, :phones) || [], &{:phone, &1})

      have =
        LeaderIdentifier
        |> Ash.Query.filter(leader_id == ^leader.id)
        |> Ash.read!(authorize?: false)
        |> MapSet.new(&{&1.kind, &1.value})

      inputs =
        for {kind, value} = id <- Enum.uniq(wanted), id not in have do
          %{
            organization_id: leader.organization_id,
            leader_id: leader.id,
            kind: kind,
            value: value
          }
        end

      case Ash.bulk_create(inputs, LeaderIdentifier, :add,
             authorize?: false,
             return_errors?: true,
             stop_on_error?: true
           ) do
        %{status: :success} -> {:ok, leader}
        %{errors: errors} -> {:error, errors}
      end
    end)
  end
end
