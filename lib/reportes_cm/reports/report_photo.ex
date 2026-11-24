defmodule ReportesCm.Reports.ReportPhoto do
  @moduledoc """
  Photo a leader sent privately. The file lives in `ReportesCm.Storage`
  (`storage_key`); `forwarded_at` marks that it was already forwarded to the group.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Reports,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "report_photos"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read]

    create :store do
      primary? true
      accept [:organization_id, :message_id, :chat_id, :storage_key, :mimetype, :received_at]
    end

    update :mark_forwarded do
      accept []
      change set_attribute(:forwarded_at, &DateTime.utc_now/0)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :message_id, :string, allow_nil?: false, public?: true
    attribute :chat_id, :string, allow_nil?: false, public?: true
    attribute :storage_key, :string, allow_nil?: false, public?: true
    attribute :mimetype, :string, allow_nil?: false, public?: true
    attribute :received_at, :utc_datetime, allow_nil?: false, public?: true
    attribute :forwarded_at, :utc_datetime, public?: true
    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
  end

  identities do
    identity :unique_message, [:organization_id, :message_id]
  end
end
