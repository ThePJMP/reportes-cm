defmodule ReportesCm.Reports.CmRecordChange do
  @moduledoc """
  What the history sync found different in Church Metrics from our local copy: a record whose
  value changed (`:updated`) or that no longer exists there (`:deleted`, the local row is removed).
  No foreign keys: it must outlive the record it describes.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Reports,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "cm_record_changes"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read]

    create :record do
      accept [
        :organization_id,
        :cm_id,
        :campus_cm_id,
        :category_cm_id,
        :service_at,
        :week_reference,
        :kind,
        :old_value,
        :new_value
      ]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :organization_id, :uuid, allow_nil?: false, public?: true
    attribute :cm_id, :integer, allow_nil?: false, public?: true
    attribute :campus_cm_id, :integer, public?: true
    attribute :category_cm_id, :integer, public?: true
    attribute :service_at, :utc_datetime, public?: true
    attribute :week_reference, :integer, public?: true

    attribute :kind, :atom,
      constraints: [one_of: [:updated, :deleted]],
      allow_nil?: false,
      public?: true

    attribute :old_value, :float, public?: true
    attribute :new_value, :float, public?: true
    create_timestamp :inserted_at
  end
end
