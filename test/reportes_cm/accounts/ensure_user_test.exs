defmodule ReportesCm.Accounts.EnsureUserTest do
  use ReportesCm.DataCase, async: false

  alias ReportesCm.Accounts

  @pw "supersecreta1"

  test "admin?/1" do
    assert Accounts.admin?(%{role: :admin})
    refute Accounts.admin?(%{role: :viewer})
    refute Accounts.admin?(nil)
  end

  test "stores viewer and coordinator roles, admin column stays in sync" do
    {:ok, v} = Accounts.ensure_user("v@x.mx", @pw, :viewer, [])
    {:ok, c} = Accounts.ensure_user("c@x.mx", @pw, :coordinator, [])
    assert {v.role, v.admin} == {:viewer, false}
    assert {c.role, c.admin} == {:coordinator, false}
  end

  test "promotes a non-admin but never demotes an admin" do
    {:ok, _} = Accounts.ensure_user("p@x.mx", @pw, :viewer, [])
    {:ok, p} = Accounts.ensure_user("p@x.mx", @pw, :admin, [])
    assert {p.role, p.admin} == {:admin, true}
    assert {:error, :is_admin} = Accounts.ensure_user("p@x.mx", @pw, :coordinator, [])
  end
end
