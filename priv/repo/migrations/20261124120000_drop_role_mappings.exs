defmodule ReportesCm.Repo.Migrations.DropRoleMappings do
  @moduledoc """
  Los roles pasaron a ser sinónimos de categoría (migración category_synonyms).
  El `down` recrea la tabla vacía; los datos viven en `categories.synonyms`.
  """

  use Ecto.Migration

  def up do
    drop table(:role_mappings)
  end

  def down do
    create table(:role_mappings, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :key, :text, null: false
      add :label, :text, null: false
      add :synonyms, {:array, :text}, null: false, default: []

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :organization_id,
          references(:organizations,
            column: :id,
            name: "role_mappings_organization_id_fkey",
            type: :uuid,
            prefix: "public"
          ),
          null: false

      add :category_id,
          references(:categories,
            column: :id,
            name: "role_mappings_category_id_fkey",
            type: :uuid,
            prefix: "public"
          ),
          null: false
    end

    create unique_index(:role_mappings, [:organization_id, :key],
             name: "role_mappings_unique_key_index"
           )
  end
end
