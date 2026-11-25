defmodule ReportesCm.Reports.CmRecord do
  @moduledoc """
  Local copy of a Church Metrics record (published by the bot or entered
  there). It is the history used to compute the map metrics and the weekly summary.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Reports,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "cm_records"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read, :destroy]

    create :upsert do
      primary? true

      accept [
        :organization_id,
        :cm_id,
        :campus_cm_id,
        :category_cm_id,
        :service_time_cm_id,
        :service_at,
        :timezone,
        :week_reference,
        :value
      ]

      upsert? true
      upsert_identity :unique_cm_id

      upsert_fields [
        :campus_cm_id,
        :category_cm_id,
        :service_time_cm_id,
        :service_at,
        :timezone,
        :week_reference,
        :value
      ]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :cm_id, :integer, allow_nil?: false, public?: true
    attribute :campus_cm_id, :integer, allow_nil?: false, public?: true
    attribute :category_cm_id, :integer, allow_nil?: false, public?: true
    attribute :service_time_cm_id, :integer, public?: true
    # `service_date_time` as CM delivers it (UTC); the campus zone is separate.
    attribute :service_at, :utc_datetime, allow_nil?: false, public?: true
    attribute :timezone, :string, public?: true
    attribute :week_reference, :integer, public?: true
    attribute :value, :float, allow_nil?: false, public?: true
    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
  end

  identities do
    identity :unique_cm_id, [:organization_id, :cm_id]
  end
end
