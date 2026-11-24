defmodule ReportesCm.Reports.Report do
  @moduledoc "A received WhatsApp message and what was done with it."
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

      # The job is enqueued in the same transaction: either report and job both exist, or neither.
      change after_action(fn _changeset, report, _context ->
               case Oban.insert(
                      ReportesCm.Reports.Workers.ParseReport.new(%{report_id: report.id})
                    ) do
                 {:ok, _job} -> {:ok, report}
                 {:error, error} -> {:error, error}
               end
             end)
    end

    # Message from someone not yet authorized: stored without a job (not read, no AI spent)
    # until an admin authorizes them.
    create :hold do
      accept [:organization_id, :message_id, :chat_id, :sender, :text, :received_at]
      change set_attribute(:status, :held)
    end

    # On authorizing the sender: moves to the normal flow (read and published).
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
