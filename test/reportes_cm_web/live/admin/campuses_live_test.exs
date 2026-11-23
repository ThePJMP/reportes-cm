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

  test "admin saves a campus's address, coordinates and host", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    campus =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "CJ 518"},
        authorize?: false
      )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")

    view
    |> form("#campus-form-#{campus.id}", %{
      "address" => "Calle 1 #2",
      "postal_code" => "77500",
      "latitude" => "21.1619",
      "longitude" => "-86.8515",
      "host_name" => "Ana López"
    })
    |> render_submit()

    assert %{postal_code: "77500", latitude: 21.1619, longitude: -86.8515, host_name: "Ana López"} =
             Ash.get!(Setup.Campus, campus.id, authorize?: false)
  end

  test "invalid coordinates are rejected and nothing is saved", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    campus =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "CJ 518"},
        authorize?: false
      )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")

    view
    |> form("#campus-form-#{campus.id}", %{"latitude" => "200", "longitude" => "-86"})
    |> render_submit()

    assert %{latitude: nil} = Ash.get!(Setup.Campus, campus.id, authorize?: false)
  end

  test "campuses with coordinates appear on the map", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    placed =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "CJ 518"},
        authorize?: false
      )

    Setup.upsert_campus!(%{organization_id: org.id, cm_id: 94, name: "CJ 94"}, authorize?: false)
    Setup.edit_campus!(placed, %{latitude: 21.16, longitude: -86.85}, authorize?: false)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")

    assert has_element?(view, "#campus-map[data-markers*='CJ 518']")
    refute has_element?(view, "#campus-map[data-markers*='CJ 94']")
  end

  test "the list can be searched and filtered", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    a =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "CJ 518"},
        authorize?: false
      )

    b =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 94, name: "CdP Tierra Maya"},
        authorize?: false
      )

    Setup.edit_campus!(a, %{latitude: 21.1, longitude: -86.8}, authorize?: false)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")

    view |> form("#campus-filter", %{"q" => "tierra"}) |> render_change()
    assert has_element?(view, "#campus-row-#{b.id}")
    refute has_element?(view, "#campus-row-#{a.id}")

    view |> form("#campus-filter", %{"q" => "", "filter" => "no_location"}) |> render_change()
    assert has_element?(view, "#campus-row-#{b.id}")
    refute has_element?(view, "#campus-row-#{a.id}")

    view |> form("#campus-filter", %{"q" => "zzz", "filter" => "all"}) |> render_change()
    assert has_element?(view, "#campuses-none")
  end

  test "inactive campuses are hidden by default", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    live_c =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 1, name: "Vivo"}, authorize?: false)

    dead =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 2, name: "Viejo", active: false},
        authorize?: false
      )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")
    assert has_element?(view, "#campus-row-#{live_c.id}")
    refute has_element?(view, "#campus-row-#{dead.id}")

    view |> form("#campus-filter", %{"q" => "", "filter" => "all"}) |> render_change()
    assert has_element?(view, "#campus-row-#{dead.id}")

    view |> form("#campus-filter", %{"q" => "", "filter" => "inactive"}) |> render_change()
    assert has_element?(view, "#campus-row-#{dead.id}")
    refute has_element?(view, "#campus-row-#{live_c.id}")
  end
end
