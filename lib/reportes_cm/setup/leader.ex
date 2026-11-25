defmodule ReportesCm.Setup.Leader do
  @moduledoc """
  Person who messages the bot privately. Someone arriving for the first time is
  `:pending`; the admin authorizes them with one click. A person can have several
  chat ids (as sent by WAHA: `@c.us` or `@lid`, uninterpreted) and several
  phones, stored in `leader_identifiers`, e.g. if they change number or arrive through both routes.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    primary_read_warning?: false,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  @lists [
    :chat_ids,
    :phones,
    :campus_ids,
    :requested_campus_ids,
    :last_event_action,
    :last_event_at
  ]

  postgres do
    table "leaders"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:destroy]

    # Always loads the identifier and campus lists (aggregates over their tables).
    read :read do
      primary? true
      prepare build(load: @lists)
    end

    create :request do
      accept [:organization_id, :name]
      argument :chat_ids, {:array, :string}, allow_nil?: false, default: []
      argument :phones, {:array, :string}, allow_nil?: false, default: []
      change __MODULE__.SyncIdentifiers
      change load(@lists)
    end

    # Adds ids/phones without removing existing ones (the caller supplies the union).
    update :attach_ids do
      require_atomic? false
      argument :chat_ids, {:array, :string}, allow_nil?: false, default: []
      argument :phones, {:array, :string}, allow_nil?: false, default: []
      change __MODULE__.SyncIdentifiers
      change load(@lists)
    end

    update :request_campuses do
      require_atomic? false
      argument :requested_campus_ids, {:array, :uuid}, allow_nil?: false
      change __MODULE__.SyncCampuses
      change load(@lists)
    end

    update :authorize do
      require_atomic? false
      change set_attribute(:status, :authorized)
      change {__MODULE__.RecordEvent, action: :authorized}
      change load(@lists)
    end

    update :edit do
      require_atomic? false
      accept [:name, :notes]
      argument :campus_ids, {:array, :uuid}
      change __MODULE__.SyncCampuses
      change load(@lists)
    end

    update :revoke do
      require_atomic? false
      change set_attribute(:status, :revoked)
      change {__MODULE__.RecordEvent, action: :revoked}
      change load(@lists)
    end
  end

  # Admin sees everything; the rest only leaders linked to their `campus_ids`. Writes stay admin-only for now.
  policies do
    bypass actor_attribute_equals(:role, :admin) do
      authorize_if actor_attribute_equals(:active, true)
    end

    policy action_type(:read) do
      forbid_unless actor_attribute_equals(:active, true)

      authorize_if expr(
                     exists(campus_links, requested == false and campus_id in ^actor(:campus_ids))
                   )
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
    attribute :notes, :string, public?: true

    attribute :status, :atom,
      constraints: [one_of: [:pending, :authorized, :revoked]],
      allow_nil?: false,
      default: :pending,
      public?: true

    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
    has_many :identifiers, ReportesCm.Setup.LeaderIdentifier
    has_many :campus_links, ReportesCm.Setup.LeaderCampus
    has_many :events, ReportesCm.Setup.LeaderEvent
  end

  # Lists read from `leader_identifiers` (chat ids as sent by WAHA, phones) and `leader_campuses`
  # (`campus_ids`: where the leader can report; `requested_campus_ids`: what they said on first
  # contact, which the admin confirms when authorizing).
  aggregates do
    first :last_event_action, :events, :action do
      sort inserted_at: :desc
      public? true
    end

    first :last_event_at, :events, :inserted_at do
      sort inserted_at: :desc
      public? true
    end

    list :chat_ids, :identifiers, :value do
      filter expr(kind == :chat)
      sort inserted_at: :asc
      public? true
    end

    list :phones, :identifiers, :value do
      filter expr(kind == :phone)
      sort inserted_at: :asc
      public? true
    end

    list :campus_ids, :campus_links, :campus_id do
      filter expr(requested == false)
      sort inserted_at: :asc
      public? true
    end

    list :requested_campus_ids, :campus_links, :campus_id do
      filter expr(requested == true)
      sort inserted_at: :asc
      public? true
    end
  end
end
