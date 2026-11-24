defmodule ReportesCm.Setup.SynonymSuggestion do
  @moduledoc """
  Cómo escribió un líder un rol que el parser no conocía y Claude sí resolvió
  («liderer» → líder). Queda pendiente hasta que el admin lo aprueba (pasa a ser
  sinónimo del rol) o lo descarta. `count` = cuántas veces se vio.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "synonym_suggestions"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read]

    create :suggest do
      primary? true
      accept [:organization_id, :category_key, :text]
    end

    update :seen_again do
      accept []
      change atomic_update(:count, expr(count + 1))
    end

    update :resolve do
      accept [:status]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :category_key, :string, allow_nil?: false, public?: true
    attribute :text, :string, allow_nil?: false, public?: true
    attribute :count, :integer, allow_nil?: false, default: 1, public?: true

    attribute :status, :atom,
      allow_nil?: false,
      default: :pending,
      public?: true,
      constraints: [one_of: [:pending, :approved, :dismissed]]

    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
  end

  identities do
    identity :unique_suggestion, [:organization_id, :category_key, :text]
  end
end
