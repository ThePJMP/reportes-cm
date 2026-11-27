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
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "SG 518"},
        authorize?: false
      )

    leader =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@lid"], name: "Ana"},
        authorize?: false
      )
      |> Setup.authorize_leader!(authorize?: false)

    Setup.edit_leader!(leader, %{campus_ids: [campus.id]}, authorize?: false)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")
    assert has_element?(view, "#campus-row-#{campus.id}", "SG 518")
    assert has_element?(view, "#campus-row-#{campus.id}", "Ana")
    assert has_element?(view, "#sync-campuses")
    assert has_element?(view, "#campus-admin #new-campus-toggle")
    assert has_element?(view, "#campus-menu-#{campus.id} #deactivate-#{campus.id}")
    assert has_element?(view, "#campus-row-#{campus.id} a[href='/admin/campuses/SG%20518']")
    assert has_element?(view, "#tab-more")
  end

  test "without WhatsApp the responsible people are the users with the campus", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")

    org =
      ReportesCm.SetupFixtures.organization!(%{
        waha_url: nil,
        waha_session: nil,
        waha_api_key: nil,
        waha_webhook_secret: nil,
        report_chat_id: nil
      })

    covered = ReportesCm.SetupFixtures.campus!(org, %{cm_id: 1, name: "Norte"})
    bare = ReportesCm.SetupFixtures.campus!(org, %{cm_id: 2, name: "Sur"})
    Accounts.ensure_pastor!("pastor@iglesia.mx", "supersecreta1", [covered.id])

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")

    assert has_element?(view, "#campus-users-#{covered.id}", "pastor@iglesia.mx")
    refute has_element?(view, "#campus-users-#{bare.id}")

    view |> form("#campus-filter", %{filter: "no_leader"}) |> render_change()
    refute has_element?(view, "#campus-row-#{covered.id}")
    assert has_element?(view, "#campus-row-#{bare.id}")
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
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "SG 518"},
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
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "SG 518"},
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
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "SG 518"},
        authorize?: false
      )

    Setup.upsert_campus!(%{organization_id: org.id, cm_id: 94, name: "SG 94"}, authorize?: false)
    Setup.edit_campus!(placed, %{latitude: 21.16, longitude: -86.85}, authorize?: false)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")

    assert has_element?(view, "#campus-map[data-markers*='SG 518']")
    refute has_element?(view, "#campus-map[data-markers*='SG 94']")
  end

  test "bubbles carry the week's value and state; the counter lists campuses without report",
       %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    for {cm_id, name} <- [{102, "Líderes"}, {103, "Jóvenes"}] do
      Setup.upsert_category!(
        %{
          organization_id: org.id,
          cm_id: cm_id,
          name: name,
          kind: "Attendance",
          format: "number",
          metric: :suma
        },
        authorize?: false
      )
    end

    [reported, silent] =
      for {id, name} <- [{518, "SG 518"}, {94, "SG 94"}] do
        c =
          Setup.upsert_campus!(%{organization_id: org.id, cm_id: id, name: name},
            authorize?: false
          )

        Setup.edit_campus!(c, %{latitude: 21.16, longitude: -86.85}, authorize?: false)
      end

    # SG 518 reported the week of 16 Nov (Thursday 19); SG 94 did not.
    ReportesCm.Reports.CmRecord
    |> Ash.Changeset.for_create(:upsert, %{
      organization_id: org.id,
      cm_id: 1,
      campus_cm_id: 518,
      category_cm_id: 102,
      service_at: ~U[2026-11-19 15:00:00Z],
      value: 12
    })
    |> Ash.create!(authorize?: false)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")

    assert has_element?(view, "#map-controls select[name=week]")
    assert has_element?(view, "#campus-map[data-markers*='\"value\":12']")
    assert has_element?(view, "#unreported", "1 of 2 without a report")

    view |> element("#unreported") |> render_click()
    assert has_element?(view, "#campus-row-#{silent.id}")
    refute has_element?(view, "#campus-row-#{reported.id}")
    # The map follows the same filter as the list.
    assert_push_event(view, "markers", %{markers: [%{name: "SG 94", value: nil}]})
    assert has_element?(view, "#status-select option[value=no_record][selected]")

    view |> form("#campus-filter", %{"status" => "positive"}) |> render_change()
    refute has_element?(view, "#campus-row-#{silent.id}")
    view |> form("#campus-filter", %{"status" => "all"}) |> render_change()
    assert has_element?(view, "#campus-row-#{reported.id}")

    # Heatmap: switching mode keeps the markers; weight is nil without a record, 0 stays 0.
    view |> element("#mode-heatmap") |> render_click()
    assert has_element?(view, "#mode-heatmap[aria-pressed=true]")
    assert_push_event(view, "markers", %{mode: "heatmap", markers: markers})
    assert Enum.find(markers, &(&1.name == "SG 94")).weight == nil
    assert Enum.find(markers, &(&1.name == "SG 518")).weight == 1.0
    view |> element("#mode-markers") |> render_click()

    view |> form("#map-controls", %{"metric" => "103"}) |> render_change()
    assert_push_event(view, "markers", %{markers: [%{value: 0} | _]})
  end

  test "the list can be searched and filtered", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    a =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "SG 518"},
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

  describe "creating and deactivating" do
    setup do
      Req.Test.set_req_test_to_shared()
      on_exit(&Req.Test.set_req_test_to_private/0)

      Req.Test.stub(ReportesCm.ChurchMetrics.Client, fn conn ->
        conn |> Plug.Conn.put_status(201) |> Req.Test.json(%{"id" => 777})
      end)

      Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
      %{org: ReportesCm.SetupFixtures.organization!()}
    end

    test "a new campus is created in CM and appears in the list", %{conn: conn} do
      {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")

      view
      |> form("#new-campus-form",
        campus: %{name: "GP 101 SM 22", day_of_week: "4", time_of_day: "20:00"}
      )
      |> render_submit()

      campus = Ash.read_one!(Setup.Campus, authorize?: false)
      assert campus.cm_id == 777
      assert has_element?(view, "#campus-row-#{campus.id}", "GP 101 SM 22")
    end

    test "deactivating a campus hides it from the active list", %{conn: conn, org: org} do
      campus =
        Setup.upsert_campus!(%{organization_id: org.id, cm_id: 518, name: "SG 518"},
          authorize?: false
        )

      {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/campuses")
      view |> element("#deactivate-#{campus.id}") |> render_click()

      refute has_element?(view, "#campus-row-#{campus.id}")
      assert %{active: false} = Ash.get!(Setup.Campus, campus.id, authorize?: false)
    end
  end
end
