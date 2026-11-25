defmodule ReportesCm.Setup.LeaderEvent do
  @moduledoc """
  Audit trail of what happened to a leader: authorized, revoked, merged (`detail` holds the
  person absorbed) or attached automatically through a shared phone (`detail` holds the new
  chat id and phone). `actor` is the admin who did it, or nil when the bot did.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "leader_events"
    repo ReportesCm.Repo

    references do
      reference :leader, on_delete: :delete
      reference :actor, on_delete: :nilify
    end
  end

  actions do
    defaults [:read]

    create :record do
      accept [:leader_id, :actor_id, :action, :detail]
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :action, :atom,
      constraints: [one_of: [:authorized, :revoked, :merged, :auto_attached]],
      allow_nil?: false,
      public?: true

    attribute :detail, :map, allow_nil?: false, default: %{}, public?: true
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :leader, ReportesCm.Setup.Leader, allow_nil?: false, public?: true
    belongs_to :actor, ReportesCm.Accounts.User, public?: true
  end
end
