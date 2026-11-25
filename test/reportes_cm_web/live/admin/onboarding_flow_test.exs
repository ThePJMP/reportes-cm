defmodule ReportesCmWeb.Admin.OnboardingFlowTest do
  @moduledoc "Characterization: initial wizard step and summary, before making WhatsApp optional."
  use ReportesCmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ReportesCm.{Accounts, SetupFixtures}
  alias ReportesCm.Setup.Settings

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

  setup %{conn: conn} do
    admin = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    {:ok, _} = Settings.save(%{anthropic_api_key: "sk-ant-x"}, admin)
    %{conn: log_in(conn, "admin@iglesia.mx")}
  end

  test "Claude + CM done but no WAHA: the wizard opens at Done, WhatsApp is optional", %{
    conn: conn
  } do
    org =
      SetupFixtures.organization!(%{
        waha_url: nil,
        waha_api_key: nil,
        waha_session: nil,
        waha_webhook_secret: nil,
        report_chat_id: nil
      })

    SetupFixtures.campus!(org, %{cm_id: 1, name: "Cancún"})
    SetupFixtures.counted_category!(org)

    {:ok, view, _} = live(conn, "/admin/onboarding")

    # A focused page: no side menu while setting up.
    refute has_element?(view, "#admin-nav")
    assert has_element?(view, "#panel-5")
    assert has_element?(view, "#summary li", "Optional")
    refute has_element?(view, "#summary li", "Pending")

    # WhatsApp comes after Church Metrics, and can be skipped straight to Done.
    ids =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[id^=step-]")
      |> Enum.map(&LazyHTML.attribute(&1, "id"))

    assert List.flatten(ids) == ["step-0", "step-1", "step-3", "step-4", "step-2", "step-5"]
    # Without WhatsApp configured the step is a choice; the form appears only on request.
    view |> element("#step-2") |> render_click()
    refute has_element?(view, "#waha-form")
    view |> element("#skip-optional") |> render_click()
    assert has_element?(view, "#panel-5")

    view |> element("#step-2") |> render_click()
    view |> element("#open-waha") |> render_click()
    assert has_element?(view, "#waha-form")
  end

  test "everything configured: the wizard opens at Done and no summary is shown",
       %{
         conn: conn
       } do
    org = SetupFixtures.organization!()
    SetupFixtures.campus!(org, %{cm_id: 1, name: "Cancún"})
    SetupFixtures.counted_category!(org)

    {:ok, view, _} = live(conn, "/admin/onboarding")

    assert has_element?(view, "#panel-5")
    # Every step is done, so nothing is listed.
    refute has_element?(view, "#summary")
    assert has_element?(view, "#open-assistant")
  end

  describe "history import status on the Done step" do
    alias ReportesCm.Reports.Workers.SyncHistory

    setup %{conn: conn} do
      org = SetupFixtures.organization!()
      SetupFixtures.campus!(org, %{cm_id: 1, name: "Cancún"})
      SetupFixtures.counted_category!(org)
      %{conn: conn}
    end

    defp set_state(job, state, errors \\ []) do
      job
      |> Ecto.Changeset.change(state: state, errors: errors)
      |> ReportesCm.Repo.update!()
    end

    test "a running import shows the note", %{conn: conn} do
      Oban.insert!(SyncHistory.new(%{}))
      {:ok, view, _} = live(conn, "/admin/onboarding")
      assert has_element?(view, "#history-note")
      refute has_element?(view, "#history-failed")
    end

    test "a discarded import shows the reason and can be retried", %{conn: conn} do
      Oban.insert!(SyncHistory.new(%{}))
      |> set_state("discarded", [%{"error" => "unauthorized", "attempt" => 3}])

      {:ok, view, _} = live(conn, "/admin/onboarding")
      assert has_element?(view, "#history-failed", "unauthorized")
      refute has_element?(view, "#history-note")

      view |> element("#retry-history") |> render_click()
      assert has_element?(view, "#history-note")
      refute has_element?(view, "#history-failed")
    end

    test "a finished import, and the recent-only jobs, show nothing", %{conn: conn} do
      Oban.insert!(SyncHistory.new(%{})) |> set_state("completed")
      Oban.insert!(SyncHistory.new(%{recent: true}))

      {:ok, view, _} = live(conn, "/admin/onboarding")
      refute has_element?(view, "#history-note")
      refute has_element?(view, "#history-failed")
    end
  end

  describe "categories step" do
    setup do
      org = SetupFixtures.organization!()
      SetupFixtures.campus!(org, %{cm_id: 1, name: "Cancún"})
      a = SetupFixtures.category!(org, %{name: "Door count"})
      b = SetupFixtures.category!(org, %{name: "Kids room"})
      SetupFixtures.category!(org, %{name: "Giving", format: "currency"})
      %{a: a, b: b}
    end

    test "opens here when nothing counts; lists the account's categories, not money ones",
         %{conn: conn, a: a, b: b} do
      {:ok, view, _} = live(conn, "/admin/onboarding")
      assert has_element?(view, "#panel-4")
      assert has_element?(view, "#category-#{a.id}")
      assert has_element?(view, "#category-#{b.id}")
      assert has_element?(view, "#categories-form li", "Door count")
      refute has_element?(view, "#categories-form li", "Giving")
    end

    test "cannot continue without one that counts; saving moves on", %{conn: conn, a: a, b: b} do
      {:ok, view, _} = live(conn, "/admin/onboarding")

      view |> form("#categories-form") |> render_submit()
      assert has_element?(view, "#panel-4")

      view
      |> form("#categories-form", metric: %{a.id => "total", b.id => "suma"})
      |> render_submit()

      assert has_element?(view, "#panel-2")
      assert Ash.get!(ReportesCm.Setup.Category, a.id, authorize?: false).metric == :total
      assert Ash.get!(ReportesCm.Setup.Category, b.id, authorize?: false).metric == :suma
    end
  end
end
