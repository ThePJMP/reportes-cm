defmodule ReportesCmWeb.Admin.CampusesLiveTest do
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

  test "lists campuses with their authorized leaders", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    campus =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "CJ 518"},
        authorize?: false
      )

    leader =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@lid"], name: "Ana"},
        authorize?: false
      )
      |> Setup.authorize_leader!(authorize?: false)

    Setup.edit_leader!(leader, %{campus_id: campus.id}, authorize?: false)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")
    assert has_element?(view, "#campus-row-#{campus.id}", "CJ 518")
    assert has_element?(view, "#campus-row-#{campus.id}", "Ana")
    assert has_element?(view, "#sync-campuses")
  end

  test "an empty system explains where campuses come from", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")
    assert has_element?(view, "#campuses-empty")
  end
end
