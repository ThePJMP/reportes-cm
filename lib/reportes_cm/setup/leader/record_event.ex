defmodule ReportesCm.Setup.Leader.RecordEvent do
  @moduledoc """
  Writes a `LeaderEvent` in the same transaction as the action, so the change and its audit
  trail succeed or fail together. The actor is the admin who ran it (nil when the bot did).
  """
  use Ash.Resource.Change

  alias ReportesCm.Setup.LeaderEvent

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    Ash.Changeset.after_action(changeset, fn _changeset, leader ->
      Ash.create!(
        LeaderEvent,
        %{
          leader_id: leader.id,
          actor_id: actor && actor.id,
          action: Keyword.fetch!(opts, :action)
        },
        action: :record,
        authorize?: false
      )

      {:ok, leader}
    end)
  end
end
