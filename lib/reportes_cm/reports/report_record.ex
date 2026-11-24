defmodule ReportesCm.Reports.ReportRecord do
  @moduledoc "Un valor (categoría) de un reporte, pendiente o ya publicado en Church Metrics."
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Reports,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "report_records"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read]

    create :create do
      primary? true

      accept [
        :report_id,
        :campus_cm_id,
        :category_cm_id,
        :service_time_cm_id,
        :date,
        :value
      ]
    end

    update :mark_posted do
      accept [:cm_record_id]
      change set_attribute(:status, :posted)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :campus_cm_id, :integer, allow_nil?: false, public?: true
    attribute :category_cm_id, :integer, allow_nil?: false, public?: true
    attribute :service_time_cm_id, :integer, public?: true
    attribute :date, :date, allow_nil?: false, public?: true
    attribute :value, :integer, allow_nil?: false, public?: true

    attribute :status, :atom,
      allow_nil?: false,
      default: :pending,
      public?: true,
      constraints: [one_of: [:pending, :posted]]

    attribute :cm_record_id, :integer, public?: true
    timestamps()
  end

  relationships do
    belongs_to :report, ReportesCm.Reports.Report, allow_nil?: false
  end
end
