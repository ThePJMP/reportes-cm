defmodule ReportesCm.Setup.Leader do
  @moduledoc """
  Person who messages the bot privately. Someone arriving for the first time is
  `:pending`; the admin authorizes them with one click. A person can have several
  `chat_ids` (as sent by WAHA: `@c.us` or `@lid`, uninterpreted) and several
  `phones`, e.g. if they change number or arrive through both routes.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "leaders"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read, :destroy]

    create :request do
      accept [:organization_id, :chat_ids, :name, :phones]
      change __MODULE__.SyncIdentifiers
    end

    # Adds ids/phones without removing existing ones (the caller supplies the union).
    update :attach_ids do
      require_atomic? false
      accept [:chat_ids, :phones]
      change __MODULE__.SyncIdentifiers
    end

    update :request_campuses do
      require_atomic? false
      accept [:requested_campus_ids]
      change __MODULE__.SyncCampuses
    end

    update :authorize do
      change set_attribute(:status, :authorized)
    end

    update :edit do
      require_atomic? false
      accept [:name, :notes, :campus_ids]
      change __MODULE__.SyncCampuses
    end

    update :revoke do
      change set_attribute(:status, :revoked)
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
    attribute :chat_ids, {:array, :string}, allow_nil?: false, default: [], public?: true
    attribute :name, :string, public?: true
    attribute :notes, :string, public?: true
    attribute :phones, {:array, :string}, allow_nil?: false, default: [], public?: true

    # Campuses (ids from `campuses`) the leader can report for.
    attribute :campus_ids, {:array, :uuid}, allow_nil?: false, default: [], public?: true

    # What the leader said on first contact; the admin confirms it when authorizing.
    attribute :requested_campus_ids, {:array, :uuid},
      allow_nil?: false,
      default: [],
      public?: true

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
  end

  # Read from `leader_campuses` (FK-backed); the arrays above are only the write-side mirror.
  aggregates do
    list :linked_campus_ids, :campus_links, :campus_id do
      filter expr(requested == false)
      public? true
    end

    list :asked_campus_ids, :campus_links, :campus_id do
      filter expr(requested == true)
      public? true
    end
  end
end
