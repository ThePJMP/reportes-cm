defmodule ReportesCm.Setup.SynonymSuggestion do
  @moduledoc """
  A name the system did not know: how a leader wrote a role the parser missed and
  Claude resolved ("liderer" → líder), or a category someone asked the assistant
  about and it could not match (`category_key` nil), or a campus name it could not match
  (`kind` `:campus`; approving makes it an alias of the campus the admin picks). It stays pending until the admin
  approves it (it becomes a synonym of a category) or discards it. `count` = times seen.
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
      accept [:organization_id, :category_key, :text, :kind]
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

    # nil: the assistant heard a name it could not place; the admin picks the category when approving.
    attribute :category_key, :string, public?: true

    attribute :kind, :atom,
      allow_nil?: false,
      default: :category,
      public?: true,
      constraints: [one_of: [:category, :campus]]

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
    identity :unique_suggestion, [:organization_id, :kind, :category_key, :text],
      nils_distinct?: false
  end
end
