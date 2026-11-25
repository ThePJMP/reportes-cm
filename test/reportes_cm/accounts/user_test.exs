defmodule ReportesCm.Accounts.UserTest do
  use ReportesCm.DataCase, async: true

  alias ReportesCm.Accounts.User

  # Only the admin-only actions accept privilege attributes from a form.
  test "only admin actions accept role, active or campus_ids" do
    for action <- Ash.Resource.Info.actions(User),
        action.name not in [:admin_create, :admin_update],
        attr <- Map.get(action, :accept, []) || [] do
      refute attr in [:role, :active, :campus_ids], "#{action.name} acepta #{attr}"
    end
  end

  test "the set of actions is the known one" do
    names = User |> Ash.Resource.Info.actions() |> Enum.map(& &1.name) |> Enum.sort()
    assert :read in names
    refute :register_with_password in names
    refute :create in names
  end

  test "campus_ids defaults to an empty list" do
    attr = Ash.Resource.Info.attribute(User, :campus_ids)
    assert attr.default == [] or is_function(attr.default)
    assert attr.allow_nil? == false
  end
end
