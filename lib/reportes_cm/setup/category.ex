defmodule ReportesCm.Setup.Category do
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "categories"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read, :destroy]

    update :deactivate do
      change set_attribute(:active, false)
    end

    # How metrics count this category (chosen by the admin; the sync leaves it alone).
    update :classify do
      accept [:metric, :supervision]
    end

    # What leaders call it in their reports (the bot understands these names).
    update :set_synonyms do
      accept [:synonyms]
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

    create :upsert do
      primary? true

      accept [
        :organization_id,
        :cm_id,
        :name,
        :kind,
        :format,
        :active,
        :parent_cm_id,
        :metric,
        :supervision,
        :synonyms
      ]

      upsert? true
      upsert_identity :unique_cm_id
      upsert_fields [:name, :kind, :format, :active, :parent_cm_id]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :cm_id, :integer, allow_nil?: false, public?: true
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :kind, :string, public?: true
    attribute :format, :string, public?: true
    # Parent category in Church Metrics: groups its children and takes no values of its own.
    attribute :parent_cm_id, :integer, public?: true

    # How it counts in metrics (chosen by the admin; the sync leaves it alone):
    # :suma = adds to attendance, :total = already the full attendance, :none/nil = does not count.
    attribute :metric, :atom, public?: true, constraints: [one_of: [:suma, :total, :none]]
    # Its value measures meeting supervision (feeds "without constant supervision").
    attribute :supervision, :boolean, allow_nil?: false, default: false, public?: true

    attribute :synonyms, {:array, :string}, allow_nil?: false, default: [], public?: true

    attribute :active, :boolean, allow_nil?: false, default: true, public?: true
    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
  end

  identities do
    identity :unique_cm_id, [:organization_id, :cm_id]
  end

  @doc """
  Categories that hold values: parents (those another category lists as
  `parent_cm_id`) are dropped, since Church Metrics computes them. An "Attendance" without children is a leaf.
  """
  def leaves(categories) do
    parents = MapSet.new(for c <- categories, c.parent_cm_id, do: c.parent_cm_id)
    Enum.reject(categories, &MapSet.member?(parents, &1.cm_id))
  end
end
