defmodule ReportesCm.Setup.ServiceTime do
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "service_times"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read, :destroy]

    update :deactivate do
      change set_attribute(:active, false)
    end

    create :upsert do
      primary? true

      accept [
        :organization_id,
        :cm_id,
        :campus_cm_id,
        :day_of_week,
        :time_of_day,
        :cm_timezone,
        :active
      ]

      upsert? true
      upsert_identity :unique_cm_id
      upsert_fields [:campus_cm_id, :day_of_week, :time_of_day, :cm_timezone, :active]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :cm_id, :integer, allow_nil?: false, public?: true
    attribute :campus_cm_id, :integer, public?: true
    attribute :day_of_week, :integer, public?: true
    # "HH:MM:SS", tal como lo entrega Church Metrics
    attribute :time_of_day, :string, public?: true
    attribute :cm_timezone, :string, public?: true
    attribute :active, :boolean, allow_nil?: false, default: true, public?: true
    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
  end

  identities do
    identity :unique_cm_id, [:organization_id, :cm_id]
  end
end
