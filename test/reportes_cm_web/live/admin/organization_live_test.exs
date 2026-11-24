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

  test "admin sets and clears the weekly summary day", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()
    assert is_nil(org.summary_day)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/organization")
    view |> form("#org-form", org: %{summary_day: "1"}) |> render_submit()
    assert [%{summary_day: 1}] = Ash.read!(Organization, authorize?: false)

    view |> form("#org-form", org: %{summary_day: ""}) |> render_submit()
    assert [%{summary_day: nil}] = Ash.read!(Organization, authorize?: false)
  end

  test "admin tunes the correction window and the outlier check", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()
    assert {org.correction_window_days, org.outlier_factor, org.outlier_min_weeks} == {7, 3, 4}

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/organization")

    view
    |> form("#org-form",
      org: %{correction_window_days: "3", outlier_factor: "5", outlier_min_weeks: "6"}
    )
    |> render_submit()

    assert [%{correction_window_days: 3, outlier_factor: 5, outlier_min_weeks: 6}] =
             Ash.read!(Organization, authorize?: false)

    # Vacío conserva lo guardado.
    view |> form("#org-form", org: %{correction_window_days: ""}) |> render_submit()
    assert [%{correction_window_days: 3}] = Ash.read!(Organization, authorize?: false)
  end

  test "discover fills the session and group selectors from WAHA", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    ReportesCm.SetupFixtures.organization!(%{waha_session: "default"})
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/organization")

    Req.Test.stub(ReportesCm.WhatsApp.Waha, fn conn ->
      case conn.request_path do
        "/api/sessions" ->
          Req.Test.json(conn, [%{"name" => "default", "status" => "WORKING"}])

        "/api/default/groups" ->
          Req.Test.json(conn, %{"111@g.us" => %{}, "222@g.us" => %{}})

        "/api/default/chats/overview" ->
          Req.Test.json(conn, [
            %{"id" => "111@g.us", "subject" => "Grupo de pruebas"},
            %{"id" => %{"_serialized" => "222@g.us"}, "name" => "Otro"},
            %{"id" => "999@g.us", "name" => "Fantasma (ya saliste)"}
          ])
      end
    end)

    view |> element("#discover-waha") |> render_click()

    assert has_element?(view, "select#org_waha_session option", "default")

    assert has_element?(
             view,
             "select#org_report_chat_id option[value='111@g.us']",
             "Grupo de pruebas"
           )

    assert has_element?(view, "select#org_report_chat_id option[value='222@g.us']", "Otro")
    refute has_element?(view, "select#org_report_chat_id option[value='999@g.us']")
  end

  test "when WAHA rejects the lists the fields stay as text", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    ReportesCm.SetupFixtures.organization!(%{waha_session: "default"})
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/organization")

    Req.Test.stub(ReportesCm.WhatsApp.Waha, &Plug.Conn.send_resp(&1, 403, "forbidden"))
    view |> element("#discover-waha") |> render_click()

    assert has_element?(view, "input#org_waha_session")
    assert has_element?(view, "input#org_report_chat_id")
  end
end
