defmodule ReportesCmWeb.Admin.UsersLiveTest do
  use ReportesCmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ReportesCm.Accounts

  defp log_in(conn, user) do
    strategy = AshAuthentication.Info.strategy!(ReportesCm.Accounts.User, :password)

    {:ok, signed_in} =
      AshAuthentication.Strategy.action(strategy, :sign_in, %{
        "email" => to_string(user.email),
        "password" => "supersecreta1"
      })

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(signed_in)
  end

  defp admin_view(conn) do
    admin = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    {:ok, view, _} = live(log_in(conn, admin), "/admin/users")
    {admin, view}
  end

  defp user(email, role) do
    {:ok, u} = Accounts.ensure_user(email, "supersecreta1", role, [])
    u
  end

  defp reload(actor, u), do: Enum.find(Accounts.list_users(actor), &(&1.id == u.id))

  test "admin sees a row per user", %{conn: conn} do
    other = user("v@iglesia.mx", :viewer)
    {admin, view} = admin_view(conn)
    assert has_element?(view, "#users-table")
    assert has_element?(view, "#users-#{admin.id}")
    assert has_element?(view, "#users-#{other.id}")
  end

  test "admin creates a user", %{conn: conn} do
    {admin, view} = admin_view(conn)

    view
    |> form("#new-user-form",
      user: %{email: "nuevo@iglesia.mx", password: "supersecreta1", role: "coordinator"}
    )
    |> render_submit()

    new = Enum.find(Accounts.list_users(admin), &(to_string(&1.email) == "nuevo@iglesia.mx"))
    assert new.role == :coordinator
    assert has_element?(view, "#users-#{new.id}")
  end

  test "bad create keeps the form and shows an error", %{conn: conn} do
    user("dup@iglesia.mx", :viewer)
    {_, view} = admin_view(conn)

    for {email, pw} <- [{"corto@iglesia.mx", "123"}, {"dup@iglesia.mx", "supersecreta1"}] do
      view |> form("#new-user-form", user: %{email: email, password: pw}) |> render_submit()
      assert has_element?(view, "#users-error")
      assert has_element?(view, "#new-user-form")
    end
  end

  test "admin changes a role", %{conn: conn} do
    u = user("v@iglesia.mx", :viewer)
    {admin, view} = admin_view(conn)

    view
    |> element("#user-#{u.id}-role")
    |> render_change(%{"user_id" => u.id, "value" => "coordinator"})

    assert reload(admin, u).role == :coordinator
  end

  test "admin deactivates and reactivates", %{conn: conn} do
    u = user("v@iglesia.mx", :viewer)
    {admin, view} = admin_view(conn)

    view |> element("#user-#{u.id}-toggle-active") |> render_click()
    refute reload(admin, u).active
    view |> element("#user-#{u.id}-toggle-active") |> render_click()
    assert reload(admin, u).active
  end

  test "the only active admin cannot be deactivated or demoted", %{conn: conn} do
    {admin, view} = admin_view(conn)

    view |> element("#user-#{admin.id}-toggle-active") |> render_click()
    assert has_element?(view, "#users-error")
    assert reload(admin, admin).active

    view
    |> element("#user-#{admin.id}-role")
    |> render_change(%{"user_id" => admin.id, "value" => "viewer"})

    assert has_element?(view, "#users-error")
    assert reload(admin, admin).role == :admin
  end

  test "non-admins and anonymous visitors are redirected", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/admin/users")

    for role <- [:coordinator, :viewer] do
      u = user("#{role}@iglesia.mx", role)
      assert {:error, {:redirect, _}} = live(log_in(conn, u), "/admin/users")
    end
  end
end
