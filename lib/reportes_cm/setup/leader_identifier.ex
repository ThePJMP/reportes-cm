defmodule ReportesCm.Setup.LeaderIdentifier do
  @moduledoc """
  A chat id (as sent by WAHA, uninterpreted) or phone that identifies a leader. The unique
  index on `(organization_id, kind, value)` is what guarantees one person per identifier.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "leader_identifiers"
    repo ReportesCm.Repo

    references do
      reference :leader, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :add do
      accept [:organization_id, :leader_id, :kind, :value]
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :atom,
      constraints: [one_of: [:chat, :phone]],
      allow_nil?: false,
      public?: true

    attribute :value, :string, allow_nil?: false, public?: true
    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false, public?: true
    belongs_to :leader, ReportesCm.Setup.Leader, allow_nil?: false, public?: true
  end

  identities do
    identity :unique_value, [:organization_id, :kind, :value]
  end
end
