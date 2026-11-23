defmodule ReportesCm.Repo.Migrations.AddLeaderMultipleIds do
  @moduledoc """
  `chat_id`/`phone` pasan a listas `chat_ids`/`phones`. Se copian los datos
  antes de quitar las columnas viejas; `down` hace el camino inverso (con
  varios ids por líder, se queda con el primero).
  """

  use Ecto.Migration

  def up do
    drop_if_exists unique_index(:leaders, [:organization_id, :chat_id],
                     name: "leaders_unique_chat_index"
                   )

    alter table(:leaders) do
      add :chat_ids, {:array, :text}, null: false, default: []
      add :phones, {:array, :text}, null: false, default: []
    end

    execute """
    UPDATE leaders SET
      chat_ids = ARRAY[chat_id],
      phones = CASE WHEN phone IS NULL OR phone = '' THEN '{}'::text[] ELSE ARRAY[phone] END
    """

    alter table(:leaders) do
      remove :chat_id
      remove :phone
    end
  end

  def down do
    alter table(:leaders) do
      add :phone, :text
      add :chat_id, :text
    end

    execute "UPDATE leaders SET chat_id = chat_ids[1], phone = phones[1]"

    alter table(:leaders) do
      modify :chat_id, :text, null: false
      remove :phones
      remove :chat_ids
    end

    create unique_index(:leaders, [:organization_id, :chat_id], name: "leaders_unique_chat_index")
  end
end
