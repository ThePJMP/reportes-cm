defmodule ReportesCm.Setup.LeaderCampus do
  @moduledoc """
  A campus a leader can report for (`requested: false`) or asked for on first contact
  (`requested: true`). Both foreign keys cascade, so a deleted campus or leader leaves no stale rows.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "leader_campuses"
    repo ReportesCm.Repo

    references do
      reference :leader, on_delete: :delete
      reference :campus, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :add do
      accept [:leader_id, :campus_id, :requested]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :requested, :boolean, allow_nil?: false, default: false, public?: true
    timestamps()
  end

  relationships do
    belongs_to :leader, ReportesCm.Setup.Leader, allow_nil?: false, public?: true
    belongs_to :campus, ReportesCm.Setup.Campus, allow_nil?: false, public?: true
  end

  identities do
    identity :unique_link, [:leader_id, :campus_id, :requested]
  end
end
