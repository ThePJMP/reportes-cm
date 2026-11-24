defmodule ReportesCmWeb.Admin.SettingsLiveTest do
  use ReportesCmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ReportesCm.Accounts
  alias ReportesCm.Setup.Settings

  # Sign in through the password strategy so the user carries a token.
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

  test "anonymous users are sent to sign in", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/admin/settings")
  end

  test "non-admins are kept out", %{conn: conn} do
    user =
      Ash.Seed.seed!(ReportesCm.Accounts.User, %{
        email: "otro@iglesia.mx",
        hashed_password: Bcrypt.hash_pwd_salt("supersecreta1"),
        confirmed_at: DateTime.utc_now()
      })

    assert {:error, {:redirect, %{to: "/"}}} = live(log_in(conn, user), "/admin/settings")
  end

  test "admin saves the key; the page only shows the last 4 characters", %{conn: conn} do
    admin = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    {:ok, view, _} = live(log_in(conn, admin), "/admin/settings")
    assert has_element?(view, "#key-status", "No key configured")

    html =
      view
      |> form("#settings-form",
        settings: %{anthropic_api_key: "sk-ant-secreta-9876", anthropic_model: "claude-opus-5"}
      )
      |> render_submit()

    assert has_element?(view, "#key-status", "9876")
    refute html =~ "sk-ant-secreta"
    assert Settings.current().anthropic_api_key == "sk-ant-secreta-9876"
    assert Settings.current().anthropic_model == "claude-opus-5"
  end

  test "the UI follows the organization's language", %{conn: conn} do
    admin = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    Ash.create!(ReportesCm.Setup.Organization, %{timezone: "UTC", language: "es"})

    {:ok, view, _} = live(log_in(conn, admin), "/admin/settings")
    assert has_element?(view, "#key-status", "Aún no hay llave")
    assert has_element?(view, "#nav-dashboard", "Resumen")
  end
end
