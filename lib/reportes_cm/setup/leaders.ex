defmodule ReportesCm.Setup.Leaders do
  @moduledoc """
  Lookup and merging of leaders by chat ids and phones. It is the only
  place that modifies those lists, to avoid duplicate people.
  """
  require Ash.Query

  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Leader, LeaderEvent}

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
  Registers a first-time sender as `:pending`. If a concurrent message from the same chat won
  the race (the unique index rejects ours), returns the leader that won instead of failing.
  """
  def request(org_id, attrs) do
    Setup.request_leader!(Map.put(attrs, :organization_id, org_id), authorize?: false)
  rescue
    e in Ash.Error.Invalid ->
      case attrs
           |> Map.get(:chat_ids)
           |> List.wrap()
           |> Enum.find_value(&find_by_chat(org_id, &1)) do
        %Leader{} = leader -> leader
        nil -> reraise e, __STACKTRACE__
      end
  end

  @doc """
  Authorizes (or restores) the leader. If they have no campus yet, the ones requested on
  first contact are assigned, and their held messages enter the normal flow.
  """
  def authorize(%Leader{} = leader, actor \\ nil) do
    leader = Setup.authorize_leader!(leader, actor: actor, authorize?: false)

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

  @doc "Revokes the leader's access."
  def revoke(%Leader{} = leader, actor \\ nil) do
    Setup.revoke_leader!(leader, actor: actor, authorize?: false)
  end

  @doc "Appends to the leader's audit trail. `actor` is the admin, or nil for the bot."
  def record(%Leader{id: id}, action, actor \\ nil, detail \\ %{}) do
    Ash.create!(
      LeaderEvent,
      %{leader_id: id, actor_id: actor && actor.id, action: action, detail: detail},
      action: :record,
      authorize?: false
    )
  end

  @doc """
  Adds an id (and phone) to an existing leader, without repeating. It is done by the bot
  (someone writing from a new chat with a known phone), so it is recorded without actor.
  """
  def attach(leader, chat_id, phone) do
    {:ok, attached} =
      ReportesCm.Repo.transaction(fn ->
        attached =
          Setup.attach_leader_ids!(
            leader,
            %{
              chat_ids: Enum.uniq(leader.chat_ids ++ [chat_id]),
              phones: Enum.uniq(leader.phones ++ List.wrap(phone))
            },
            authorize?: false
          )

        record(attached, :auto_attached, nil, %{chat_id: chat_id, phone: phone})
        attached
      end)

    attached
  end

  @doc "Moves the ids and phones from `source` to `target` and deletes `source`."
  def merge(source, target, actor \\ nil)
  def merge(%Leader{id: id}, %Leader{id: id} = target, _actor), do: target

  def merge(source, target, actor) do
    # The source goes first: its identifiers would collide with the target's new ones.
    {:ok, target} =
      ReportesCm.Repo.transaction(fn ->
        Ash.destroy!(source, authorize?: false)

        record(target, :merged, actor, %{
          name: source.name,
          chat_ids: source.chat_ids,
          phones: source.phones
        })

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
