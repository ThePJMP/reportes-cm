defmodule ReportesCm.Demo.ModeTest do
  use ReportesCmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ReportesCm.Assistant
  alias ReportesCm.Assistant.Budget
  alias ReportesCm.Demo.Mode

  setup do
    org = ReportesCm.SetupFixtures.organization!()
    campus = ReportesCm.SetupFixtures.campus!(org, %{cm_id: 1, name: "Norte"})
    %{campus: campus}
  end

  defp demo_on do
    Application.put_env(:reportes_cm, :demo_mode, true)
    on_exit(fn -> Application.delete_env(:reportes_cm, :demo_mode) end)
  end

  test "/demo is a 404 and nothing is hooked on a normal installation", %{conn: conn} do
    refute Mode.enabled?()
    assert get(conn, "/demo").status == 404
  end

  describe "demo mode" do
    setup do
      demo_on()
      :ok
    end

    test "a visit creates a viewer with the campuses and logs them in", %{conn: conn, campus: c} do
      conn = get(conn, "/demo")
      assert redirected_to(conn) == "/admin"

      user = Ash.read!(ReportesCm.Accounts.User, authorize?: false) |> hd()
      assert user.role == :viewer
      assert user.campus_ids == [c.id]
      assert {:ok, _view, _html} = live(recycle(conn), "/admin")
    end

    test "onboarding and the WhatsApp-only screens stay unreachable", %{conn: conn} do
      conn = get(conn, "/demo")

      for path <- ~w(/admin/leaders /admin/review /admin/onboarding) do
        assert {:error, {kind, %{to: "/admin"}}} = live(recycle(conn), path)
        assert kind in [:redirect, :live_redirect], path
      end
    end

    test "a visitor created before the dataset existed gets the campuses on their next visit",
         %{conn: conn, campus: c} do
      Ash.read!(ReportesCm.Setup.Campus, authorize?: false)
      |> Enum.each(&Ash.destroy!(&1, authorize?: false))

      conn = get(conn, "/demo")
      [visitor] = Ash.read!(ReportesCm.Accounts.User, authorize?: false)
      assert visitor.campus_ids == []

      # The dataset is initialized afterwards.
      late =
        ReportesCm.SetupFixtures.campus!(
          c |> Ash.load!(:organization) |> Map.get(:organization),
          %{cm_id: 2, name: "Sur"}
        )

      assert {:ok, _view, _html} = live(recycle(conn), "/admin")
      [visitor] = Ash.read!(ReportesCm.Accounts.User, authorize?: false)
      assert visitor.campus_ids == [late.id]
      assert visitor.role == :viewer
    end

    test "campus scope is only synced in demo mode and never for other users" do
      user = ReportesCm.Accounts.ensure_pastor!("p@x.com", "supersecreta1", [])
      assert Mode.sync_visitor(user).campus_ids == []
      Application.delete_env(:reportes_cm, :demo_mode)
      v = Mode.visitor!()
      assert Mode.sync_visitor(v) == v
    end

    test "configuration screens need a visitor session", %{conn: conn} do
      for path <- ~w(/admin/settings /admin/organization /admin/users /admin/config) do
        assert {:error, {:redirect, %{to: "/demo"}}} = live(conn, path), path
      end
    end

    test "configuration screens are read-only: notice, disabled controls, sample data", %{
      conn: conn
    } do
      org = hd(Ash.read!(ReportesCm.Setup.Organization, authorize?: false))

      Ash.update!(
        org,
        %{
          cm_api_key: "SECRET-CM-KEY",
          waha_api_key: "SECRET-WAHA-KEY",
          waha_url: "https://real.example.org",
          name: "Real Church"
        },
        authorize?: false
      )

      ReportesCm.Setup.Settings.save(%{"anthropic_api_key" => "sk-real-9999"}, nil)
      conn = get(conn, "/demo")

      for path <- ~w(/admin/settings /admin/organization /admin/users /admin/config) do
        {:ok, view, html} = live(recycle(conn), path)
        assert has_element?(view, "#read-only-notice"), path
        assert has_element?(view, "fieldset[disabled]"), path
        refute html =~ "SECRET", path
        refute html =~ "9999", path
        refute html =~ "real.example.org", path
        refute html =~ "Real Church", path
      end

      {:ok, view, _} = live(recycle(conn), "/admin/organization")
      assert has_element?(view, "fieldset[disabled] #sync-org")
      assert has_element?(view, "#webhook-url", "example.invalid")
    end

    test "the users screen lists only sample accounts, not other visitors", %{conn: conn} do
      other = Mode.visitor!()
      conn = get(conn, "/demo")
      {:ok, view, html} = live(recycle(conn), "/admin/users")

      assert has_element?(view, "#users-table li", "admin@demo.invalid")
      refute html =~ to_string(other.email)
      refute html =~ "visitor-"
    end

    test "the full navigation is shown, without WhatsApp-only entries", %{conn: conn} do
      conn = get(conn, "/demo")
      {:ok, view, _} = live(recycle(conn), "/admin")

      for id <- ~w(nav-dashboard nav-assistant nav-campuses nav-config nav-users tab-more),
          do: assert(has_element?(view, "##{id}"), id)

      refute has_element?(view, "#nav-leaders")
      refute has_element?(view, "#nav-review")
    end

    test "every write event on the configuration screens is refused in the backend", %{
      conn: conn,
      campus: c
    } do
      conn = get(conn, "/demo")
      before_users = length(Ash.read!(ReportesCm.Accounts.User, authorize?: false))

      before_limits =
        {Budget.config(:user_daily_questions), Budget.config(:global_monthly_tokens)}

      events = [
        {"/admin/users", "create",
         %{"user" => %{"email" => "x@y.z", "password" => "password123"}}},
        {"/admin/users", "set_role", %{"user_id" => "demo-viewer-1", "role" => "admin"}},
        {"/admin/users", "toggle_active", %{"user_id" => "demo-admin"}},
        {"/admin/settings", "save", %{"settings" => %{"user_daily_questions" => "999"}}},
        {"/admin/organization", "save", %{"org" => %{"name" => "Hacked"}}},
        {"/admin/organization", "sync", %{}},
        {"/admin/organization", "discover", %{}},
        {"/admin/config", "add_name",
         %{"kind" => "campus", "entity" => c.id, "name" => "Hacked alias"}},
        {"/admin/config", "remove_name", %{"kind" => "campus", "id" => c.id, "name" => "x"}}
      ]

      for {path, event, params} <- events do
        {:ok, view, _} = live(recycle(conn), path)
        assert render_hook(view, event, params) =~ "Not available in the demo environment", event
      end

      assert length(Ash.read!(ReportesCm.Accounts.User, authorize?: false)) == before_users

      assert before_limits ==
               {Budget.config(:user_daily_questions), Budget.config(:global_monthly_tokens)}

      assert Ash.get!(ReportesCm.Setup.Campus, c.id, authorize?: false).aliases == c.aliases
      assert hd(Ash.read!(ReportesCm.Setup.Organization, authorize?: false)).name != "Hacked"
    end

    test "the overview shows the demo badge and the assistant entry", %{conn: conn} do
      conn = get(conn, "/demo")
      {:ok, view, _} = live(recycle(conn), "/admin")

      assert has_element?(view, "#demo-badge")
      assert has_element?(view, "#ask-assistant")
      assert has_element?(view, "#suggested-0")
      assert has_element?(view, "#nav-assistant")
    end

    test "a campus page renders for a visitor and an unknown one goes back to the list", %{
      conn: conn
    } do
      conn = get(conn, "/demo")
      {:ok, view, _} = live(recycle(conn), "/admin/campuses/Norte")

      assert has_element?(view, "#campus-stats")
      assert has_element?(view, "#campus-history")
      assert has_element?(view, "#ask-about-campus")

      assert {:error, {:live_redirect, %{to: "/admin/campuses"}}} =
               live(recycle(conn), "/admin/campuses/Nope")
    end

    test "the campuses list is read-only exploration: no campus administration", %{
      conn: conn,
      campus: c
    } do
      conn = get(conn, "/demo")
      {:ok, view, _} = live(recycle(conn), "/admin/campuses")

      assert has_element?(view, "#campus-row-#{c.id}")
      assert has_element?(view, "#status-select")
      refute has_element?(view, "#campus-menu-#{c.id}")
      refute has_element?(view, "#new-campus")
      assert has_element?(view, "#campus-filter")
      refute has_element?(view, "#campus-admin")
      refute has_element?(view, "#sync-campuses")
      assert has_element?(view, "#tab-campuses[aria-current=page]")
      refute has_element?(view, "#tab-assistant[aria-current]")
    end

    test "the webhook is refused and outbound calls never leave", %{conn: conn} do
      assert post(conn, "/webhooks/waha", %{}).status == 404
      assert {:error, :demo_read_only} = Mode.request(url: "http://127.0.0.1:1")
    end

    test "write events on the campuses page are blocked in the backend", %{conn: conn, campus: c} do
      conn = get(conn, "/demo")
      {:ok, view, _} = live(recycle(conn), "/admin/campuses")

      html = render_hook(view, "deactivate_campus", %{"id" => c.id})
      assert html =~ "Not available in the demo environment"
      assert Ash.get!(ReportesCm.Setup.Campus, c.id, authorize?: false).active
      assert render_hook(view, "sync", %{}) =~ "Not available in the demo environment"
    end

    test "visitors never see each other's conversation" do
      a = Mode.visitor!()
      b = Mode.visitor!()
      refute a.id == b.id

      Assistant.add_message!(%{user_id: a.id, role: :user, content: "private question"},
        authorize?: false
      )

      assert [_] = Assistant.recent_messages!(a.id, 10, authorize?: false)
      assert [] = Assistant.recent_messages!(b.id, 10, authorize?: false)
    end

    test "two independent visitors get separate identities, conversations and quotas" do
      Application.put_env(:reportes_cm, :assistant_ask, fn _actor, messages, _opts ->
        {:ok,
         %{
           answer: "echo: " <> List.last(messages).content,
           tool_calls: [],
           usage: %{input: 1, output: 1}
         }}
      end)

      on_exit(fn -> Application.delete_env(:reportes_cm, :assistant_ask) end)

      # Two browser contexts = two separate cookie jars.
      a = get(build_conn(), "/demo")
      b = get(build_conn(), "/demo")
      assert [_, _] = Ash.read!(ReportesCm.Accounts.User, authorize?: false)

      {:ok, va, _} = live(recycle(a), "/assistant")
      {:ok, vb, _} = live(recycle(b), "/assistant")

      va |> form("#assistant-form", %{"question" => "question from A"}) |> render_submit()
      render_async(va)
      assert render(va) =~ "echo: question from A"
      refute render(vb) =~ "question from A"

      # A reload keeps A's own session and conversation; B still sees nothing of A.
      {:ok, va2, _} = live(recycle(a), "/assistant")
      assert render(va2) =~ "echo: question from A"
      {:ok, vb2, _} = live(recycle(b), "/assistant")
      refute render(vb2) =~ "question from A"

      # B asks too; A starting over deletes only A's conversation.
      vb2 |> form("#assistant-form", %{"question" => "question from B"}) |> render_submit()
      render_async(vb2)
      va2 |> element("#assistant-new") |> render_click()
      refute render(va2) =~ "question from A"
      {:ok, vb3, _} = live(recycle(b), "/assistant")
      assert render(vb3) =~ "echo: question from B"

      # Quota is per visitor: exhausting A's day leaves B able to ask.
      [ua, ub] = Ash.read!(ReportesCm.Accounts.User, authorize?: false)

      for u <- [ua, ub], do: assert(:ok = Budget.check(u))
      for _ <- 1..8, do: Budget.record(ua, 10, 10)
      assert {:error, :user_daily} = Budget.check(ua)
      assert :ok = Budget.check(ub)
    end

    test "the assistant shows the demo notices with the real limits", %{conn: conn} do
      conn = get(conn, "/demo")
      {:ok, view, _} = live(recycle(conn), "/assistant")

      assert has_element?(view, "#demo-badge")
      assert has_element?(view, "#demo-usage-notice")
      assert has_element?(view, "#demo-usage-limits", "8 of 8")
      assert has_element?(view, "#demo-privacy-notice")
      refute has_element?(view, "#demo-budget-exhausted")

      [visitor] = Ash.read!(ReportesCm.Accounts.User, authorize?: false)
      Budget.record(visitor, 10, 10)
      {:ok, view, _} = live(recycle(conn), "/assistant")
      assert has_element?(view, "#demo-usage-limits", "7 of 8")
    end

    test "when the global budget is spent the notice says so and asking stays refused", %{
      conn: conn
    } do
      conn = get(conn, "/demo")
      [visitor] = Ash.read!(ReportesCm.Accounts.User, authorize?: false)
      Budget.record(visitor, 200_000, 100_000)
      assert {:error, :global_monthly} = Budget.check(visitor)

      {:ok, view, _} = live(recycle(conn), "/assistant")
      assert has_element?(view, "#demo-budget-exhausted")
      refute has_element?(view, "#demo-usage-notice")
      assert has_element?(view, "#demo-privacy-notice")
    end

    test "assistant limits are the demo ones" do
      assert Budget.config(:user_daily_questions) == 8
      assert Budget.config(:global_monthly_tokens) == 300_000
    end

    test "the daily cap is per visitor and the global cap stops everyone" do
      a = Mode.visitor!()
      b = Mode.visitor!()

      for _ <- 1..8, do: Budget.record(a, 10, 10)
      assert {:error, :user_daily} = Budget.check(a)
      assert :ok = Budget.check(b)

      Budget.record(b, 200_000, 100_000)
      assert {:error, :global_monthly} = Budget.check(b)
    end

    test "a visitor reaches the assistant and cannot sign out", %{conn: conn} do
      conn = get(conn, "/demo")
      {:ok, view, _} = live(recycle(conn), "/assistant")

      assert has_element?(view, "#nav-assistant")
      assert has_element?(view, "#demo-badge")
      refute has_element?(view, "#nav-sign-out")
    end
  end
end
