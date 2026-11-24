defmodule ReportesCm.Setup.RoleMapping do
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "role_mappings"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true
      accept [:organization_id, :key, :label, :synonyms, :category_id]
    end

    update :add_synonym do
      require_atomic? false
      argument :synonym, :string, allow_nil?: false

      change fn changeset, _ ->
        synonym = Ash.Changeset.get_argument(changeset, :synonym)
        current = Ash.Changeset.get_attribute(changeset, :synonyms)

        Ash.Changeset.force_change_attribute(
          changeset,
          :synonyms,
          Enum.uniq(current ++ [synonym])
        )
      end
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :key, :string, allow_nil?: false, public?: true
    attribute :label, :string, allow_nil?: false, public?: true
    attribute :synonyms, {:array, :string}, allow_nil?: false, default: [], public?: true
    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
    belongs_to :category, ReportesCm.Setup.Category, allow_nil?: false
  end

  identities do
    identity :unique_key, [:organization_id, :key]
  end
end
