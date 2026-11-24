defmodule ReportesCm.Accounts.CharacterizationTest do
  use ReportesCmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ReportesCm.Accounts
  alias ReportesCm.Accounts.User
  alias ReportesCm.Assistant.Scope
  alias ReportesCm.AssistantFixtures

  defp log_in(conn, email) do
    strategy = AshAuthentication.Info.strategy!(User, :password)

    {:ok, user} =
      AshAuthentication.Strategy.action(strategy, :sign_in, %{
        "email" => email,
        "password" => "supersecreta1"
      })

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end

  test "admin: true has Scope.campus_cm_ids == :all" do
    %{admin: admin} = AssistantFixtures.seed!()
    assert ReportesCm.Accounts.admin?(admin)
    assert Scope.campus_cm_ids(admin) == :all
  end

  test "a pastor with campus_ids [] sees []" do
    pastor = Accounts.ensure_pastor!("vacio@iglesia.mx", "supersecreta1", [])
    assert Scope.campus_cm_ids(pastor) == []
  end

  test "a pastor with campus_ids sees only those cm_ids" do
    %{pastor: pastor} = AssistantFixtures.seed!()
    refute ReportesCm.Accounts.admin?(pastor)
    assert Scope.campus_cm_ids(pastor) == [1]
  end

  test "ensure_pastor returns {:error, :is_admin} for an admin" do
    %{admin: admin} = AssistantFixtures.seed!()

    assert {:error, :is_admin} =
             Accounts.ensure_pastor(to_string(admin.email), "supersecreta1", [])
  end

  test "ensure_admin! on an existing pastor promotes and resets the password" do
    %{pastor: pastor} = AssistantFixtures.seed!()
    email = to_string(pastor.email)

    promoted = Accounts.ensure_admin!(email, "nueva-clave-9")
    assert promoted.id == pastor.id
    assert ReportesCm.Accounts.admin?(promoted)

    strategy = AshAuthentication.Info.strategy!(User, :password)

    assert {:ok, _} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               "email" => email,
               "password" => "nueva-clave-9"
             })

    assert {:error, _} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               "email" => email,
               "password" => "supersecreta1"
             })
  end

  test "User columns" do
    names = User |> Ash.Resource.Info.attributes() |> Enum.map(& &1.name)

    assert Enum.sort(names) ==
             Enum.sort([
               :id,
               :email,
               :hashed_password,
               :confirmed_at,
               :admin,
               :campus_ids,
               :role,
               :active
             ])
  end

  test "a signed-in pastor on /admin is redirected to /", %{conn: conn} do
    AssistantFixtures.seed!()
    assert {:error, {kind, %{to: "/"}}} = live(log_in(conn, "pastor@iglesia.mx"), "/admin")
    assert kind in [:redirect, :live_redirect]
  end

  test "an admin can enter /admin", %{conn: conn} do
    AssistantFixtures.seed!()
    assert {:ok, _view, _html} = live(log_in(conn, "admin@iglesia.mx"), "/admin")
  end
end
