defmodule ReportesCm.Accounts.RoleTest do
  use ReportesCm.DataCase, async: false

  alias ReportesCm.Accounts.User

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

    # `coordinator` was folded into `viewer`: scope comes from campus_ids, not from the role.
    assert {:error, _} = Ash.Type.apply_constraints(attr.type, :coordinator, attr.constraints)
    assert {:ok, :viewer} = Ash.Type.apply_constraints(attr.type, :viewer, attr.constraints)
  end
end
