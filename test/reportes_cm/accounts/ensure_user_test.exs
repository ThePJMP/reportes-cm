defmodule ReportesCm.Accounts.EnsureUserTest do
  use ReportesCm.DataCase, async: false

  alias ReportesCm.Accounts

  @pw "supersecreta1"

  test "admin?/1" do
    assert Accounts.admin?(%{role: :admin})
    refute Accounts.admin?(%{role: :viewer})
    refute Accounts.admin?(nil)
  end

  test "stores the viewer role" do
    {:ok, v} = Accounts.ensure_user("v@x.mx", @pw, :viewer, [])
    assert v.role == :viewer
  end

  test "promotes a non-admin but never demotes an admin" do
    {:ok, _} = Accounts.ensure_user("p@x.mx", @pw, :viewer, [])
    {:ok, p} = Accounts.ensure_user("p@x.mx", @pw, :admin, [])
    assert p.role == :admin
    assert {:error, :is_admin} = Accounts.ensure_user("p@x.mx", @pw, :viewer, [])
  end

  test "ensure_admin! reactivates a deactivated admin (mix reportes.admin recovery)" do
    admin = Accounts.ensure_admin!("a@x.mx", @pw)
    Ash.Seed.update!(admin, %{active: false})
    assert Accounts.ensure_admin!("a@x.mx", @pw).active
    assert Accounts.admin_exists?()
  end
end
