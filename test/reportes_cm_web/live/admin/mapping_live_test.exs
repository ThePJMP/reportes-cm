defmodule ReportesCmWeb.Admin.MappingLiveTest do
  use ReportesCmWeb.ConnCase, async: false
  use Oban.Testing, repo: ReportesCm.Repo

  import Phoenix.LiveViewTest

  alias ReportesCm.{Accounts, Setup}
  alias ReportesCm.Setup.{Campus, Category}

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
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/admin/config")
  end

  test "admin chooses which categories count for the metrics; money only gets synonyms", %{
    conn: conn
  } do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    cat = fn cm_id, name, format ->
      Setup.upsert_category!(
        %{organization_id: org.id, cm_id: cm_id, name: name, format: format},
        authorize?: false
      )
    end

    attendance = cat.(1, "Attendance", "number")
    money = cat.(2, "Contributions", "currency")
    parent = cat.(3, "Asistencia", "number")

    Setup.upsert_category!(
      %{organization_id: org.id, cm_id: 4, name: "Adultos", format: "number", parent_cm_id: 3},
      authorize?: false
    )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/config?tab=categories")

    assert has_element?(view, "#metric-category-#{attendance.id}")
    assert has_element?(view, "#add-name-category-#{money.id}")
    refute has_element?(view, "#metric-form-#{money.id}")
    # a category with children is computed by CM: it holds no values
    refute has_element?(view, "#metric-category-#{parent.id}")

    view
    |> element("#metric-form-#{attendance.id}")
    |> render_change(%{"category_id" => attendance.id, "metric" => "suma"})

    assert %{metric: :suma} = Ash.get!(Category, attendance.id, authorize?: false)
  end

  test "names page opens on campuses and switches to categories", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    Setup.upsert_campus!(%{organization_id: org.id, cm_id: 1, name: "SG Oak"},
      authorize?: false
    )

    Setup.upsert_category!(
      %{organization_id: org.id, cm_id: 9, name: "Adultos", format: "number"},
      authorize?: false
    )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/config")
    assert has_element?(view, "#names-tab-campuses.tab-active")
    assert has_element?(view, "#campus-aliases")
    refute has_element?(view, "#metric-categories")

    view |> element("#names-tab-categories") |> render_click()
    assert has_element?(view, "#metric-categories")
    refute has_element?(view, "#campus-aliases")
  end

  test "campus list starts with the campuses that have names; the rest are found by search", %{
    conn: conn
  } do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    for {id, name, aliases} <- [{1, "GP 001 Norte", ["norte"]}, {2, "GP 002 Sur", []}] do
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: id, name: name}, authorize?: false)
      c = Enum.find(Ash.read!(Campus, authorize?: false), &(&1.name == name))
      Setup.map_campus!(c, %{aliases: aliases}, authorize?: false)
    end

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/config")
    assert has_element?(view, "#campus-aliases li", "GP 001 Norte")
    refute has_element?(view, "#campus-aliases li", "GP 002 Sur")

    view |> form("#campus-filter", %{q: "SUR"}) |> render_change()
    assert has_element?(view, "#campus-aliases li", "GP 002 Sur")
    refute has_element?(view, "#campus-aliases li", "GP 001 Norte")

    view |> form("#campus-filter", %{q: "zzz"}) |> render_change()
    assert has_element?(view, "#campus-none")

    view |> form("#campus-filter", %{q: ""}) |> render_change()
    view |> element("#campus-show-all") |> render_click()
    assert has_element?(view, "#campus-aliases li", "GP 002 Sur")
    assert has_element?(view, "#campus-aliases li", "GP 001 Norte")
  end

  test "an alias already naming another campus is rejected", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    for {id, name} <- [{1, "SG Oak"}, {2, "SG Centro"}],
        do:
          Setup.upsert_campus!(%{organization_id: org.id, cm_id: id, name: name},
            authorize?: false
          )

    centro = Enum.find(Ash.read!(Campus, authorize?: false), &(&1.name == "SG Centro"))
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/config")

    view |> form("#campus-filter", %{q: "centro"}) |> render_change()

    view
    |> form("#add-name-campus-#{centro.id}", %{name: "sg oák"})
    |> render_submit()

    assert Ash.get!(Campus, centro.id, authorize?: false).aliases == []
    assert has_element?(view, "#flash-error")
  end

  test "admin saves campus aliases and sets category synonyms", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    campus =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 1, name: "SG Oak"},
        authorize?: false
      )

    category =
      Setup.upsert_category!(
        %{
          organization_id: org.id,
          cm_id: 9,
          name: "Adultos",
          kind: "Attendance",
          format: "number"
        },
        authorize?: false
      )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/config")

    view |> form("#campus-filter", %{q: "oak"}) |> render_change()
    view |> form("#add-name-campus-#{campus.id}", %{name: " oak "}) |> render_submit()
    view |> form("#add-name-campus-#{campus.id}", %{name: "SG Oa"}) |> render_submit()
    assert [%{aliases: ["oak", "SG Oa"]}] = Ash.read!(Campus, authorize?: false)
    assert has_element?(view, "#names-campus-#{campus.id}", "SG Oa")

    view
    |> element("#names-campus-#{campus.id} button[phx-value-name='oak']")
    |> render_click()

    assert [%{aliases: ["SG Oa"]}] = Ash.read!(Campus, authorize?: false)

    view |> element("#names-tab-categories") |> render_click()
    assert has_element?(view, "#names-tab-categories.tab-active")

    view |> form("#add-name-category-#{category.id}", %{name: "líder"}) |> render_submit()
    view |> form("#add-name-category-#{category.id}", %{name: "lideres"}) |> render_submit()
    assert %{synonyms: ["líder", "lideres"]} = Ash.get!(Category, category.id, authorize?: false)

    view |> form("#add-name-category-#{category.id}", %{name: "  "}) |> render_submit()
    assert %{synonyms: ["líder", "lideres"]} = Ash.get!(Category, category.id, authorize?: false)
  end

  test "inbox assigns an unknown group and role, then requeues the report", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    campus =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 1, name: "SG Oak"},
        authorize?: false
      )

    category =
      Setup.upsert_category!(
        %{
          organization_id: org.id,
          cm_id: 9,
          name: "Jóvenes",
          kind: "Attendance",
          format: "number"
        },
        authorize?: false
      )

    report =
      ReportesCm.Reports.Report
      |> Ash.Changeset.for_create(:receive, %{
        organization_id: org.id,
        message_id: "m1",
        chat_id: "1@g.us",
        text: "HdC 3 apoyo",
        received_at: DateTime.utc_now()
      })
      |> Ash.create!(authorize?: false)

    report =
      Ash.update!(
        report,
        %{
          status: :needs_review,
          review: %{
            "items" => [
              %{
                "group" => "HdC",
                "reasons" => ["unknown_group"]
              }
            ]
          }
        },
        authorize?: false
      )

    role_report =
      ReportesCm.Reports.Report
      |> Ash.Changeset.for_create(:receive, %{
        organization_id: org.id,
        message_id: "m2",
        chat_id: "1@g.us",
        text: "SG Oak 3 apoyo",
        received_at: DateTime.utc_now()
      })
      |> Ash.create!(authorize?: false)
      |> Ash.update!(
        %{
          status: :needs_review,
          review: %{
            "items" => [
              %{
                "group" => "SG Oak",
                "reasons" => ["unknown_role"],
                "unknown_roles" => ["apoyo"]
              }
            ]
          }
        },
        authorize?: false
      )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/review")
    assert has_element?(view, "#review-inbox")

    view |> form("#pending-group-0", campus_id: campus.id) |> render_submit()
    assert [%{aliases: ["HdC"]}] = Ash.read!(Campus, authorize?: false)

    assert %{status: :received} =
             Ash.get!(ReportesCm.Reports.Report, report.id, authorize?: false)

    view |> form("#pending-role-0", category_id: category.id) |> render_submit()
    assert %{synonyms: ["apoyo"]} = Ash.get!(Category, category.id, authorize?: false)

    assert %{status: :received} =
             Ash.get!(ReportesCm.Reports.Report, role_report.id, authorize?: false)
  end

  test "admin authorizes and revokes a leader", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    leader =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@lid"], name: "Ana"},
        authorize?: false
      )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/leaders")
    assert has_element?(view, "#leader-#{leader.id}", "Pending")

    refute has_element?(view, "#leader-last-event-#{leader.id}")

    view |> element("#leader-#{leader.id} button", "Authorize") |> render_click()
    assert has_element?(view, "#leader-last-event-#{leader.id}")
    assert %{status: :authorized} = Ash.get!(Setup.Leader, leader.id, authorize?: false)

    view |> element("#leader-#{leader.id} button", "Revoke") |> render_click()
    assert %{status: :revoked} = Ash.get!(Setup.Leader, leader.id, authorize?: false)
    assert has_element?(view, "#leader-#{leader.id}", "Revoked")

    view |> element("#leader-#{leader.id} button", "Restore") |> render_click()
    assert %{status: :authorized} = Ash.get!(Setup.Leader, leader.id, authorize?: false)
  end

  test "admin approves a report for another campus", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    report =
      ReportesCm.Reports.Report
      |> Ash.Changeset.for_create(:receive, %{
        organization_id: org.id,
        message_id: "m-oc",
        chat_id: "1@lid",
        text: "SG 518\n2 líderes",
        received_at: DateTime.utc_now()
      })
      |> Ash.create!(authorize?: false)
      |> Ash.update!(
        %{
          status: :needs_review,
          review: %{"items" => [%{"group" => "SG 518", "reasons" => ["other_campus"]}]}
        },
        authorize?: false
      )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/review")
    assert has_element?(view, "#other-campus-#{report.id}")

    view |> element("#other-campus-#{report.id} button", "Approve") |> render_click()

    assert %{status: :received, review: %{"allow_other_campus" => true}} =
             Ash.get!(ReportesCm.Reports.Report, report.id, authorize?: false)
  end

  test "admin merges a pending duplicate into the real leader", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    real =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@c.us"], name: "Ana"},
        authorize?: false
      )
      |> Setup.authorize_leader!(authorize?: false)

    dup =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["9@lid"]}, authorize?: false)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/leaders")

    view
    |> form("#merge-form-#{dup.id}", %{"target_id" => real.id})
    |> render_submit()

    refute has_element?(view, "#leader-#{dup.id}")
    assert %{chat_ids: ids} = Ash.get!(Setup.Leader, real.id, authorize?: false)
    assert Enum.sort(ids) == ["1@c.us", "9@lid"]
  end

  test "admin edits a leader's name, notes and campuses", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    campus =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 1, name: "SG Oak"},
        authorize?: false
      )

    leader =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@lid"]}, authorize?: false)

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/leaders")

    view
    |> form("#leader-form-#{leader.id}",
      name: "Pastor Mario",
      notes: "reporta a Ana",
      add_campus_id: campus.id
    )
    |> render_change()

    assert %{campus_ids: ids, name: "Pastor Mario", notes: "reporta a Ana"} =
             Ash.get!(Setup.Leader, leader.id, authorize?: false)

    assert ids == [campus.id]
    assert has_element?(view, "#leader-campuses-#{leader.id}", "SG Oak")

    view |> element("#leader-campuses-#{leader.id} button") |> render_click()
    assert %{campus_ids: []} = Ash.get!(Setup.Leader, leader.id, authorize?: false)
  end

  test "authorizing assigns the requested campuses and releases the held messages", %{
    conn: conn
  } do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!()

    campus =
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: 1, name: "SG Oak"},
        authorize?: false
      )

    leader =
      Setup.request_leader!(%{organization_id: org.id, chat_ids: ["1@c.us"]}, authorize?: false)
      |> Setup.request_leader_campuses!(%{requested_campus_ids: [campus.id]}, authorize?: false)

    held =
      Ash.create!(
        ReportesCm.Reports.Report,
        %{
          organization_id: org.id,
          message_id: "m1",
          chat_id: "1@c.us",
          text: "reporte",
          received_at: DateTime.utc_now()
        },
        action: :hold,
        authorize?: false
      )

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/leaders")
    assert has_element?(view, "#leader-requested-#{leader.id}", "SG Oak")

    view |> element("#leader-#{leader.id} button", "Authorize") |> render_click()

    assert %{status: :authorized, campus_ids: ids} =
             Ash.get!(Setup.Leader, leader.id, authorize?: false)

    assert ids == [campus.id]
    assert %{status: :received} = Ash.get!(ReportesCm.Reports.Report, held.id, authorize?: false)
    assert_enqueued(worker: ReportesCm.Reports.Workers.ParseReport, args: %{report_id: held.id})
  end

  test "without WhatsApp, Leaders and Review are hidden and redirect to the overview", %{
    conn: conn
  } do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/config")

    refute has_element?(view, "#nav-leaders")
    refute has_element?(view, "#nav-review")
    assert has_element?(view, "#nav-campuses")

    for path <- ["/admin/leaders", "/admin/review"] do
      assert {:error, {:live_redirect, %{to: "/admin"}}} =
               live(log_in(conn, "admin@iglesia.mx"), path)
    end
  end

  test "the nav links every admin section and highlights the current one", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    ReportesCm.SetupFixtures.organization!()
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/review")

    for key <- ~w(leaders campuses review config) do
      assert has_element?(view, "#nav-#{key}")
    end

    refute has_element?(view, "#config-tabs")

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/settings")
    assert has_element?(view, "#nav-config[aria-current=page]")

    for key <- ~w(config organization settings) do
      assert has_element?(view, "#config-tab-#{key}")
    end

    assert has_element?(view, "#config-tab-settings[aria-current=page]")
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/review")

    assert has_element?(view, "#nav-review[aria-current=page]")
    assert has_element?(view, "#review-empty")
    refute has_element?(view, "#roles")
  end

  describe "synonym suggestions" do
    setup %{conn: conn} do
      Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
      org = ReportesCm.SetupFixtures.organization!()

      cat =
        Setup.upsert_category!(
          %{
            organization_id: org.id,
            cm_id: 9,
            name: "Líderes",
            kind: "Attendance",
            format: "number"
          },
          authorize?: false
        )

      s =
        Ash.create!(
          ReportesCm.Setup.SynonymSuggestion,
          %{organization_id: org.id, category_key: "c9", text: "liderer"},
          authorize?: false
        )

      %{conn: log_in(conn, "admin@iglesia.mx"), cat: cat, s: s}
    end

    test "approving adds the synonym to the category", %{conn: conn, cat: cat, s: s} do
      {:ok, view, _} = live(conn, "/admin/config?tab=categories")
      assert has_element?(view, "#synonym-#{s.id}")

      view |> form("#synonym-#{s.id}", %{category_id: cat.id}) |> render_submit()

      refute has_element?(view, "#synonym-#{s.id}")
      assert %{synonyms: ["liderer"]} = Ash.get!(Category, cat.id, authorize?: false)

      assert %{status: :approved} =
               Ash.get!(ReportesCm.Setup.SynonymSuggestion, s.id, authorize?: false)
    end

    test "a name the assistant could not place needs a category chosen by the admin", %{
      conn: conn,
      cat: cat
    } do
      org = hd(Ash.read!(ReportesCm.Setup.Organization, authorize?: false))
      :ok = ReportesCm.Reports.Learning.unrecognized(org, "Lideres de célula")

      [s] =
        Enum.filter(
          ReportesCm.Setup.SynonymSuggestion |> Ash.read!(authorize?: false),
          &is_nil(&1.category_key)
        )

      {:ok, view, _} = live(conn, "/admin/config?tab=categories")
      assert has_element?(view, "#nav-config-count")
      view |> form("#synonym-#{s.id}", %{category_id: cat.id}) |> render_submit()

      assert %{synonyms: ["lideres de célula"]} = Ash.get!(Category, cat.id, authorize?: false)
    end

    test "a campus name the assistant could not place becomes an alias of the chosen campus", %{
      conn: conn
    } do
      org = hd(Ash.read!(ReportesCm.Setup.Organization, authorize?: false))
      campus = ReportesCm.SetupFixtures.campus!(org, %{cm_id: 1, name: "Norte"})
      :ok = ReportesCm.Reports.Learning.unrecognized_campus(org, "SG Norte")

      [s] =
        Enum.filter(
          ReportesCm.Setup.SynonymSuggestion |> Ash.read!(authorize?: false),
          &(&1.kind == :campus)
        )

      {:ok, view, _} = live(conn, "/admin/config")
      refute has_element?(view, "#synonym-#{s.id}")

      view |> form("#campus-suggestion-#{s.id}", %{campus_id: campus.id}) |> render_submit()

      refute has_element?(view, "#campus-suggestion-#{s.id}")

      assert %{aliases: ["sg norte"]} =
               Ash.get!(ReportesCm.Setup.Campus, campus.id, authorize?: false)

      assert %{status: :approved} =
               Ash.get!(ReportesCm.Setup.SynonymSuggestion, s.id, authorize?: false)
    end

    test "dismissing leaves the category untouched", %{conn: conn, cat: cat, s: s} do
      {:ok, view, _} = live(conn, "/admin/config?tab=categories")
      view |> element("#synonym-#{s.id} button", "Dismiss") |> render_click()

      refute has_element?(view, "#synonym-#{s.id}")
      assert %{synonyms: []} = Ash.get!(Category, cat.id, authorize?: false)
    end

    test "suggestions do not clutter the WhatsApp review", %{conn: conn, s: s} do
      {:ok, view, _} = live(conn, "/admin/review")
      refute has_element?(view, "#synonym-#{s.id}")
    end
  end
end
