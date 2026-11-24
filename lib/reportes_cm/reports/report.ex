defmodule ReportesCm.Reports.Report do
  @moduledoc "Un mensaje de WhatsApp recibido y lo que se hizo con él."
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Reports,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "reports"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read]

    create :receive do
      primary? true
      accept [:organization_id, :message_id, :chat_id, :sender, :text, :received_at]

      # El job se encola en la misma transacción: o hay reporte y job, o ninguno.
      change after_action(fn _changeset, report, _context ->
               case Oban.insert(
                      ReportesCm.Reports.Workers.ParseReport.new(%{report_id: report.id})
                    ) do
                 {:ok, _job} -> {:ok, report}
                 {:error, error} -> {:error, error}
               end
             end)
    end

    # Mensaje de alguien aún no autorizado: se guarda sin job (no se lee ni se gasta IA)
    # hasta que un admin lo autorice.
    create :hold do
      accept [:organization_id, :message_id, :chat_id, :sender, :text, :received_at]
      change set_attribute(:status, :held)
    end

    # Al autorizar a quien lo mandó: pasa al flujo normal (se lee y se publica).
    update :release do
      require_atomic? false
      change set_attribute(:status, :received)

      change after_action(fn _changeset, report, _context ->
               case Oban.insert(
                      ReportesCm.Reports.Workers.ParseReport.new(%{report_id: report.id})
                    ) do
                 {:ok, _job} -> {:ok, report}
                 {:error, error} -> {:error, error}
               end
             end)
    end

    update :update do
      primary? true
      require_atomic? false
      accept [:status, :extraction, :review, :input_tokens, :output_tokens]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :message_id, :string, allow_nil?: false, public?: true
    attribute :chat_id, :string, allow_nil?: false, public?: true
    attribute :sender, :string, public?: true
    attribute :text, :string, allow_nil?: false, public?: true
    attribute :received_at, :utc_datetime, allow_nil?: false, public?: true

    attribute :status, :atom,
      allow_nil?: false,
      default: :received,
      public?: true,
      constraints: [
        one_of: [
          :received,
          :held,
          :parsed,
          :posted,
          :needs_review,
          :needs_confirmation,
          :ignored,
          :failed
        ]
      ]

    attribute :extraction, :map, public?: true
    attribute :review, :map, public?: true
    attribute :input_tokens, :integer, public?: true
    attribute :output_tokens, :integer, public?: true
    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
    has_many :records, ReportesCm.Reports.ReportRecord
  end

  identities do
    identity :unique_message, [:organization_id, :message_id]
  end
end
