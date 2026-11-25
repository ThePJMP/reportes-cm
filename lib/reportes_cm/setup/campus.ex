defmodule ReportesCm.Setup.Campus do
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "campuses"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read, :destroy]

    update :deactivate do
      change set_attribute(:active, false)
    end

    create :upsert do
      primary? true
      accept [:organization_id, :cm_id, :name, :cm_timezone, :active]
      upsert? true
      upsert_identity :unique_cm_id
      # Does not overwrite what the admin mapped (aliases, default service time).
      upsert_fields [:name, :cm_timezone, :active]
    end

    # Own data (not from Church Metrics): the sync leaves it alone.
    update :details do
      accept [
        :address,
        :city,
        :postal_code,
        :latitude,
        :longitude,
        :host_name,
        :host_phone,
        :notes
      ]
    end

    update :map do
      # The alias uniqueness check reads the other campuses, so it can't be atomic.
      require_atomic? false
      accept [:aliases, :service_time_cm_id]
      validate ReportesCm.Setup.Campus.UniqueAliases
    end
  end

  # Admin sees everything; the rest only their `campus_ids`. Writes stay admin-only for now.
  policies do
    bypass actor_attribute_equals(:role, :admin) do
      authorize_if actor_attribute_equals(:active, true)
    end

    policy action_type(:read) do
      forbid_unless actor_attribute_equals(:active, true)
      authorize_if expr(id in ^actor(:campus_ids))
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :cm_id, :integer, allow_nil?: false, public?: true
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :cm_timezone, :string, public?: true
    attribute :active, :boolean, allow_nil?: false, default: true, public?: true
    attribute :aliases, {:array, :string}, allow_nil?: false, default: [], public?: true
    attribute :service_time_cm_id, :integer, public?: true
    attribute :address, :string, public?: true
    attribute :city, :string, public?: true
    attribute :postal_code, :string, public?: true

    attribute :latitude, :float, public?: true, constraints: [min: -90.0, max: 90.0]
    attribute :longitude, :float, public?: true, constraints: [min: -180.0, max: 180.0]

    attribute :host_name, :string, public?: true
    attribute :host_phone, :string, public?: true
    attribute :notes, :string, public?: true
    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
  end

  identities do
    identity :unique_cm_id, [:organization_id, :cm_id]
  end
end
