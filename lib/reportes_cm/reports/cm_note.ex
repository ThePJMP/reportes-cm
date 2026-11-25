defmodule ReportesCm.Reports.CmNote do
  @moduledoc """
  Local copy of a Church Metrics note (the free text a leader leaves for a campus and service,
  whether it came from this bot or was typed in CM). The assistant reads it as leader text.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Reports,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "cm_notes"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read, :destroy]

    create :upsert do
      primary? true
      accept [:organization_id, :cm_id, :campus_cm_id, :service_at, :week_reference, :text]
      upsert? true
      upsert_identity :unique_cm_id
      upsert_fields [:campus_cm_id, :service_at, :week_reference, :text]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :cm_id, :integer, allow_nil?: false, public?: true
    attribute :campus_cm_id, :integer, allow_nil?: false, public?: true
    attribute :service_at, :utc_datetime, allow_nil?: false, public?: true
    attribute :week_reference, :integer, public?: true
    attribute :text, :string, allow_nil?: false, public?: true
    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
  end

  identities do
    identity :unique_cm_id, [:organization_id, :cm_id]
  end
end
