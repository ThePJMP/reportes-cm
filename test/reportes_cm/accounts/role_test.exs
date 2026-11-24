defmodule ReportesCm.Accounts.RoleTest do
  use ReportesCm.DataCase, async: false

  alias ReportesCm.Accounts.User
  alias ReportesCm.Repo

  defp seed(email, attrs \\ %{}) do
    Ash.Seed.seed!(User, Map.merge(%{email: email, hashed_password: "x"}, attrs))
  end

  test "new users are active viewers" do
    user = seed("a@x.mx")
    assert user.active == true
    assert user.role == :viewer
  end

  test "role rejects unknown values" do
    attr = Ash.Resource.Info.attribute(User, :role)
    assert {:error, _} = Ash.Type.apply_constraints(attr.type, :root, attr.constraints)

    assert {:ok, :coordinator} =
             Ash.Type.apply_constraints(attr.type, :coordinator, attr.constraints)
  end

  test "backfill: admin true -> :admin, false -> :viewer" do
    seed("c@x.mx", %{admin: true})
    seed("d@x.mx", %{admin: false})
    Repo.query!("UPDATE users SET role = 'viewer'")
    Repo.query!("UPDATE users SET role = 'admin' WHERE admin")

    roles =
      Repo.query!("SELECT email, role FROM users").rows
      |> Map.new(fn [e, r] -> {to_string(e), r} end)

    assert roles == %{"c@x.mx" => "admin", "d@x.mx" => "viewer"}
  end
end
