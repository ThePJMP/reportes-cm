defmodule ReportesCm.Accounts.AdminTest do
  use ReportesCm.DataCase, async: true

  alias ReportesCm.Accounts
  alias ReportesCm.Accounts.User

  test "ensure_admin! creates a confirmed admin who can sign in with the password" do
    user = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")

    assert ReportesCm.Accounts.admin?(user)
    assert user.confirmed_at

    strategy = AshAuthentication.Info.strategy!(User, :password)

    assert {:ok, signed_in} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               "email" => "admin@iglesia.mx",
               "password" => "supersecreta1"
             })

    assert signed_in.id == user.id
  end

  test "ensure_admin! promotes an existing user instead of duplicating it" do
    first = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    second = Accounts.ensure_admin!("admin@iglesia.mx", "otra-clave-2")
    assert first.id == second.id
  end

  test "there is no public registration action" do
    refute Ash.Resource.Info.action(User, :register_with_password)
  end

  test "new users are not admins by default" do
    refute Ash.Resource.Info.attribute(User, :role).default == :admin
  end
end
