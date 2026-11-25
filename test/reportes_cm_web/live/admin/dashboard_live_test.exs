defmodule ReportesCmWeb.Admin.DashboardLiveTest do
  use ReportesCmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ReportesCm.{Accounts, Setup}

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
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/admin")
  end

  test "without WhatsApp the overview is the network status only", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin")

    assert has_element?(view, "#network-empty")
    refute has_element?(view, "#attention")
    refute has_element?(view, "#recent")
  end

  test "an empty system says everything is up to date", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    ReportesCm.SetupFixtures.organization!()
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin")

    assert has_element?(view, "#attention-empty")
    assert has_element?(view, "#recent-empty")
    refute has_element?(view, "#nav-leaders-count")
  end

  test "pending leaders and reports show up as actions and menu counts", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@lid"], name: "Ana"},
      authorize?: false
    )

    report =
      ReportesCm.Reports.Report
      |> Ash.Changeset.for_create(:receive, %{
        organization_id: org.id,
        message_id: "m1",
        chat_id: "1@lid",
        text: "SG 518\n2 líderes",
        received_at: DateTime.utc_now()
      })
      |> Ash.create!(authorize?: false)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin")

    assert has_element?(view, "#attention-leaders")
    assert has_element?(view, "#nav-leaders-count", "1")
    assert has_element?(view, "#recent-#{report.id}", "Ana")
    refute has_element?(view, "#attention-empty")
  end
end
