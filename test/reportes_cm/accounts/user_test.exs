defmodule ReportesCm.Accounts.UserTest do
  use ReportesCm.DataCase, async: true

  alias ReportesCm.Accounts.User

  # Caracterización: ninguna acción acepta atributos de privilegio por formulario.
  test "no action accepts admin or campus_ids" do
    for action <- Ash.Resource.Info.actions(User),
        attr <- Map.get(action, :accept, []) || [] do
      refute attr in [:admin, :campus_ids], "#{action.name} acepta #{attr}"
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
