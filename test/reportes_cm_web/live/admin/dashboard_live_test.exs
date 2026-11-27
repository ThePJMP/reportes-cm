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

  describe "with network data" do
    alias ReportesCm.Reports.CmRecord

    # Same week the page reads: the last complete one, Monday-based.
    defp last_monday,
      do: Date.add(ReportesCm.Metrics.monday(DateTime.utc_now(), "America/Cancun"), -7)

    defp seed_campus!(org, cm_id, name, values) do
      ReportesCm.SetupFixtures.campus!(org, %{cm_id: cm_id, name: name})

      for {v, i} <- Enum.with_index(values) do
        CmRecord
        |> Ash.Changeset.for_create(:upsert, %{
          organization_id: org.id,
          cm_id: cm_id * 1000 + i,
          campus_cm_id: cm_id,
          category_cm_id: 102,
          service_at: DateTime.new!(Date.add(last_monday(), -7 * i + 2), ~T[15:00:00]),
          value: v
        })
        |> Ash.create!(authorize?: false)
      end
    end

    setup %{conn: conn} do
      Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
      org = ReportesCm.SetupFixtures.organization!()
      ReportesCm.SetupFixtures.counted_category!(org, %{cm_id: 102, metric: :suma})
      %{conn: log_in(conn, "admin@iglesia.mx"), org: org}
    end

    test "headline, who to celebrate, who to accompany and who did not report",
         %{conn: conn, org: org} do
      seed_campus!(org, 1, "Norte", [120, 100, 100, 100, 100, 100, 100, 100])
      seed_campus!(org, 2, "Sur", [50, 80, 80, 80, 80, 80, 80, 80])
      ReportesCm.SetupFixtures.campus!(org, %{cm_id: 3, name: "Este"})

      {:ok, view, _} = live(conn, "/admin")

      assert has_element?(view, "#network-total", "170")
      assert has_element?(view, "#network-delta")
      assert has_element?(view, "#celebrate", "Norte")
      assert has_element?(view, "#accompany", "Sur")
      assert has_element?(view, "#network-missing", "Este")
      assert has_element?(view, "#ask-assistant")
      assert has_element?(view, "#network-trend circle", "")
      assert has_element?(view, "#network-trend-table tr:nth-child(8)")
      refute has_element?(view, "#network-trend-table tr:nth-child(13)")

      assert has_element?(view, "#trend-view-recorded[aria-pressed=true]")
      view |> element("#trend-view-comparable") |> render_click()
      assert has_element?(view, "#trend-view-comparable[aria-pressed=true]")
      view |> element("#trend-week-7") |> render_click()
      assert has_element?(view, "#trend-readout", "Week of")
      render_hook(view, "trend_pick", %{"i" => "99"})
      assert has_element?(view, "#trend-readout")
      refute has_element?(view, "#setup-warning")
    end

    test "warns when no category counts toward the total", %{conn: conn, org: org} do
      Ash.bulk_update!(ReportesCm.Setup.Category, :classify, %{metric: :none},
        authorize?: false,
        strategy: :stream
      )

      seed_campus!(org, 1, "Norte", [10, 9])

      {:ok, view, _} = live(conn, "/admin")
      assert has_element?(view, "#setup-warning")
    end
  end

  describe "history import failure" do
    alias ReportesCm.Reports.Workers.SyncHistory

    setup %{conn: conn} do
      Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
      %{conn: log_in(conn, "admin@iglesia.mx")}
    end

    test "a discarded import shows the reason and can be retried", %{conn: conn} do
      Oban.insert!(SyncHistory.new(%{}))
      |> Ecto.Changeset.change(state: "discarded", errors: [%{"error" => "unauthorized"}])
      |> ReportesCm.Repo.update!()

      {:ok, view, _} = live(conn, "/admin")
      assert has_element?(view, "#history-failed", "unauthorized")

      view |> element("#retry-history") |> render_click()
      refute has_element?(view, "#history-failed")
    end

    test "no failure, no warning", %{conn: conn} do
      {:ok, view, _} = live(conn, "/admin")
      refute has_element?(view, "#history-failed")
    end
  end
end
