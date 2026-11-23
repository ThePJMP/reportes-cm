defmodule ReportesCm.Setup.Organization do
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshCloak]

  postgres do
    table "organizations"
    repo ReportesCm.Repo
  end

  cloak do
    vault(ReportesCm.Vault)
    attributes([:cm_api_key, :waha_api_key, :waha_webhook_secret])
    decrypt_by_default([:cm_api_key, :waha_api_key, :waha_webhook_secret])
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true

      accept [
        :name,
        :timezone,
        :cm_email,
        :cm_api_key,
        :waha_url,
        :waha_api_key,
        :waha_session,
        :waha_webhook_secret,
        :report_chat_id
      ]
    end

    update :update do
      primary? true
      require_atomic? false

      accept [
        :name,
        :timezone,
        :cm_email,
        :cm_api_key,
        :waha_url,
        :waha_api_key,
        :waha_session,
        :waha_webhook_secret,
        :report_chat_id
      ]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, allow_nil?: false, default: "Mi organización", public?: true
    attribute :timezone, :string, allow_nil?: false, public?: true
    attribute :cm_email, :string, public?: true
    attribute :cm_api_key, :string, sensitive?: true
    attribute :waha_url, :string, public?: true
    attribute :waha_api_key, :string, sensitive?: true
    # Nula hasta que el admin la elige (el índice único admite varios NULL).
    attribute :waha_session, :string, public?: true
    attribute :waha_webhook_secret, :string, sensitive?: true
    attribute :report_chat_id, :string, public?: true
    timestamps()
  end

  identities do
    identity :unique_waha_session, [:waha_session]
  end
end
