defmodule ReportesCm.Setup.Leaders do
  @moduledoc """
  Lookup and merging of leaders by chat ids and phones. It is the only
  place that modifies those lists, to avoid duplicate people.
  """
  require Ash.Query

  alias ReportesCm.Setup
  alias ReportesCm.Setup.Leader

  def find_by_chat(org_id, chat_id), do: find(org_id, :chat, chat_id)

  def find_by_phone(_org_id, nil), do: nil
  def find_by_phone(org_id, phone), do: find(org_id, :phone, phone)

  # The unique index on (org, kind, value) guarantees at most one leader.
  defp find(org_id, kind, value) do
    Leader
    |> Ash.Query.filter(
      organization_id == ^org_id and exists(identifiers, kind == ^kind and value == ^value)
    )
    |> Ash.read_one!(authorize?: false)
  end

  @doc """
  Authorizes (or restores) the leader. If they have no campus yet, the ones requested on
  first contact are assigned, and their held messages enter the normal flow.
  """
  def authorize(%Leader{} = leader) do
    leader = Setup.authorize_leader!(leader, authorize?: false)

    leader =
      if leader.campus_ids == [] and leader.requested_campus_ids != [],
        do:
          Setup.edit_leader!(leader, %{campus_ids: leader.requested_campus_ids},
            authorize?: false
          ),
        else: leader

    ReportesCm.Reports.release_held(leader)
    leader
  end

  @doc "Adds an id (and phone) to an existing leader, without repeating."
  def attach(leader, chat_id, phone) do
    Setup.attach_leader_ids!(
      leader,
      %{
        chat_ids: Enum.uniq(leader.chat_ids ++ [chat_id]),
        phones: Enum.uniq(leader.phones ++ List.wrap(phone))
      },
      authorize?: false
    )
  end

  @doc "Moves the ids and phones from `source` to `target` and deletes `source`."
  def merge(%Leader{id: id}, %Leader{id: id} = target), do: target

  def merge(source, target) do
    # The source goes first: its identifiers would collide with the target's new ones.
    {:ok, target} =
      ReportesCm.Repo.transaction(fn ->
        Ash.destroy!(source, authorize?: false)

        Setup.attach_leader_ids!(
          target,
          %{
            chat_ids: Enum.uniq(target.chat_ids ++ source.chat_ids),
            phones: Enum.uniq(target.phones ++ source.phones)
          },
          authorize?: false
        )
      end)

    target
  end
end
