defmodule ReportesCmWeb.Admin.OrganizationLiveTest do
  use ReportesCmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ReportesCm.Accounts
  alias ReportesCm.Setup.Organization

  defp log_in(conn, email) do
    strategy = AshAuthentication.Info.strategy!(ReportesCm.Accounts.User, :password)

    {:ok, user} =
      AshAuthentication.Strategy.action(strategy, :sign_in, %{
        "email" => email,
        "password" => "supersecreta1"
      })

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end

  test "anonymous users are sent to sign in", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/admin/organization")
  end

  test "admin creates the organization; secrets are never rendered back", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/organization")
    assert has_element?(view, "#waha_api_key-status", "Sin configurar")
    refute has_element?(view, "#sync-org")

    html =
      view
      |> form("#org-form",
        org: %{
          name: "Demo Network",
          timezone: "America/Cancun",
          waha_url: "https://waha.test",
          waha_session: "default",
          report_chat_id: "120363000000000001@g.us",
          cm_email: "cm@iglesia.mx",
          waha_api_key: "waha-secreta-1",
          waha_webhook_secret: "hmac-secreto-1",
          cm_api_key: "cm-secreta-1"
        }
      )
      |> render_submit()

    assert has_element?(view, "#waha_api_key-status", "Configurada")
    assert has_element?(view, "#sync-org")
    refute html =~ "waha-secreta-1"
    refute html =~ "hmac-secreto-1"

    [org] = Ash.read!(Organization)
    assert org.waha_session == "default"
    assert org.waha_api_key == "waha-secreta-1"

    # Vacío conserva la llave y permite editar el resto.
    view |> form("#org-form", org: %{name: "Otra", waha_api_key: ""}) |> render_submit()
    [org] = Ash.read!(Organization)
    assert org.name == "Otra"
    assert org.waha_api_key == "waha-secreta-1"
  end
end
