defmodule ReportesCm.Repo.Migrations.FoldCoordinatorIntoViewer do
  @moduledoc """
  `coordinator` never differed from `viewer` (scope comes from `campus_ids`). Users are
  moved to `viewer`; their ids are kept in a side table so `down` can restore the role.
  """
  use Ecto.Migration

  def up do
    execute "CREATE TABLE folded_coordinators AS SELECT id FROM users WHERE role = 'coordinator'"
    execute "UPDATE users SET role = 'viewer' WHERE role = 'coordinator'"
  end

  def down do
    execute "UPDATE users SET role = 'coordinator' WHERE id IN (SELECT id FROM folded_coordinators)"
    execute "DROP TABLE folded_coordinators"
  end
end
