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
        :report_chat_id,
        :summary_day,
        :correction_window_days,
        :outlier_factor,
        :outlier_min_weeks,
        :publish_notes,
        :language,
        :currency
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
        :report_chat_id,
        :summary_day,
        :correction_window_days,
        :outlier_factor,
        :outlier_min_weeks,
        :publish_notes,
        :language,
        :currency
      ]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, allow_nil?: false, default: "My organization", public?: true
    attribute :timezone, :string, allow_nil?: false, public?: true
    attribute :cm_email, :string, public?: true
    attribute :cm_api_key, :string, sensitive?: true
    attribute :waha_url, :string, public?: true
    attribute :waha_api_key, :string, sensitive?: true
    # Null until the admin picks one (the unique index allows several NULLs).
    attribute :waha_session, :string, public?: true
    attribute :waha_webhook_secret, :string, sensitive?: true
    attribute :report_chat_id, :string, public?: true

    # Day of the weekly summary to the group: 0 = Sunday … 6 = Saturday (like `ServiceTime`). Nil = disabled.
    attribute :summary_day, :integer, public?: true, constraints: [min: 0, max: 6]

    # Bot report settings (see `ReportesCm.Reports.Checks`).
    # Days back to tie a correction to the last published report.
    attribute :correction_window_days, :integer,
      allow_nil?: false,
      default: 7,
      public?: true,
      constraints: [min: 1, max: 60]

    # Whether report notes (visitors, requests…) are published to Church Metrics.
    attribute :publish_notes, :boolean, allow_nil?: false, default: false, public?: true

    # A value above `outlier_factor` times the recent median asks for confirmation.
    attribute :outlier_factor, :integer,
      allow_nil?: false,
      default: 3,
      public?: true,
      constraints: [min: 2, max: 20]

    # Minimum weeks of campus history before applying that check.
    attribute :outlier_min_weeks, :integer,
      allow_nil?: false,
      default: 4,
      public?: true,
      constraints: [min: 1, max: 52]

    # UI language (see ReportesCmWeb.Gettext).
    attribute :language, :string,
      allow_nil?: false,
      default: "en",
      public?: true,
      constraints: [match: ~r/\A(en|es)\z/]

    # ISO 4217 code used to format money categories (assistant).
    attribute :currency, :string,
      allow_nil?: false,
      default: "MXN",
      public?: true,
      constraints: [match: ~r/\A[A-Z]{3}\z/]

    timestamps()
  end

  identities do
    identity :unique_waha_session, [:waha_session]
  end

  @doc "WhatsApp (WAHA) is optional: it is on once a URL and a session are configured."
  def whatsapp?(%{waha_url: url, waha_session: session}),
    do: present?(url) and present?(session)

  def whatsapp?(_), do: false

  defp present?(v), do: is_binary(v) and v != ""
end
