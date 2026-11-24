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
        :language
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
        :language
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

    # Día del resumen semanal al grupo: 0 = domingo … 6 = sábado (como `ServiceTime`). Nulo = desactivado.
    attribute :summary_day, :integer, public?: true, constraints: [min: 0, max: 6]

    # Ajustes de los reportes del bot (ver `ReportesCm.Reports.Checks`).
    # Días hacia atrás para ligar una corrección al último reporte publicado.
    attribute :correction_window_days, :integer,
      allow_nil?: false,
      default: 7,
      public?: true,
      constraints: [min: 1, max: 60]

    # Si las notas de los reportes (visitas, peticiones…) se publican en Church Metrics.
    attribute :publish_notes, :boolean, allow_nil?: false, default: false, public?: true

    # Un valor mayor que `outlier_factor` veces la mediana reciente pide confirmación.
    attribute :outlier_factor, :integer,
      allow_nil?: false,
      default: 3,
      public?: true,
      constraints: [min: 2, max: 20]

    # Semanas de historial mínimas del campus para aplicar esa comprobación.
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

    timestamps()
  end

  identities do
    identity :unique_waha_session, [:waha_session]
  end
end
