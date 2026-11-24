defmodule ReportesCm.Accounts.User.KeepActiveAdmin do
  @moduledoc """
  Refuses an update that would leave no active admin (demoting, deactivating, or both),
  since with none the setup wizard reopens to anyone.

  Runs inside the action's transaction after taking a transaction-scoped advisory lock,
  so concurrent admin updates are serialized and the check sees committed state.
  """
  use Ash.Resource.Change
  use Gettext, backend: ReportesCmWeb.Gettext

  require Ash.Query

  alias ReportesCm.Accounts.User

  # Arbitrary constant shared by every :admin_update; released at commit/rollback.
  @lock_key 7_211_042_001

  # A bulk update can bypass this guard: every row's check runs before any row is written.
  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      ReportesCm.Repo.query!("SELECT pg_advisory_xact_lock($1)", [@lock_key])

      stays_admin? =
        Ash.Changeset.get_attribute(changeset, :role) == :admin and
          Ash.Changeset.get_attribute(changeset, :active) == true

      # Checks the result, not the transition: changeset.data may be a stale struct.
      if stays_admin? or other_active_admin?(changeset.data.id) do
        changeset
      else
        Ash.Changeset.add_error(changeset,
          field: :role,
          message: gettext("At least one active admin must remain")
        )
      end
    end)
  end

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "needs the admin lock"}

  defp other_active_admin?(id) do
    User
    |> Ash.Query.filter(role == :admin and active == true and id != ^id)
    |> Ash.exists?(authorize?: false)
  end
end
