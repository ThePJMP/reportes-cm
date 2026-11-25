defmodule ReportesCmWeb.Admin.OnboardingLiveTest do
  use ReportesCmWeb.ConnCase, async: false

  use Oban.Testing, repo: ReportesCm.Repo
  import Phoenix.LiveViewTest

  alias ReportesCm.{Accounts, Setup.Organization}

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

  test "without any admin, step 0 creates the account and signs in", %{conn: conn} do
    {:ok, view, _} = live(conn, "/admin/onboarding")
    assert has_element?(view, "#account-form")

    view
    |> form("#account-form",
      account: %{email: "a@b.mx", password: "supersecreta1", password_confirmation: "otra"}
    )
    |> render_submit()

    assert has_element?(view, "#account-error")
    refute Accounts.admin_exists?()

    view
    |> form("#account-form",
      account: %{
        email: "a@b.mx",
        password: "supersecreta1",
        password_confirmation: "supersecreta1"
      }
    )
    |> render_submit()

    assert Accounts.admin_exists?()
    assert has_element?(view, "#login-form[action='/auth/user/password/sign_in']")

    # The hidden form signs in and leaves the admin in the wizard.
    conn =
      post(build_conn(), "/auth/user/password/sign_in", %{
        "user" => %{"email" => "a@b.mx", "password" => "supersecreta1"}
      })

    assert redirected_to(conn) == "/admin/onboarding"
  end

  test "once an admin exists the wizard is closed to anonymous users", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/admin/onboarding")
    assert {:error, :already_set_up} = Accounts.create_first_admin("x@y.mx", "supersecreta1")
  end

  test "WAHA URL + key alone creates the organization and lists the sessions", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/onboarding")

    Req.Test.stub(ReportesCm.WhatsApp.Waha, fn conn ->
      case conn.request_path do
        "/api/sessions" -> Req.Test.json(conn, [%{"name" => "default"}])
        "/api/default/groups" -> Req.Test.json(conn, %{"111@g.us" => %{}})
        _ -> Req.Test.json(conn, [%{"id" => "111@g.us", "subject" => "Grupo"}])
      end
    end)

    view |> element("#step-2") |> render_click()
    view |> element("#open-waha") |> render_click()

    view
    |> form("#waha-form", waha: %{waha_url: "https://waha.test", waha_api_key: "k"})
    |> render_submit()

    assert [%{waha_url: "https://waha.test", waha_session: nil}] = Ash.read!(Organization)
    assert has_element?(view, "select#waha_waha_session option", "default")

    view |> form("#session-form", waha: %{waha_session: "default"}) |> render_change()
    assert has_element?(view, "select#waha_report_chat_id option[value='111@g.us']")
  end

  test "a new organization takes the browser's time zone; an invalid one falls back", %{
    conn: conn
  } do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    Req.Test.stub(ReportesCm.WhatsApp.Waha, fn conn -> Req.Test.json(conn, []) end)

    for {sent, expected} <- [
          {"America/Bogota", "America/Bogota"},
          {"Mars/Olympus", "America/Mexico_City"}
        ] do
      Ash.bulk_destroy!(Organization, :destroy, %{}, authorize?: false)

      {:ok, view, _} =
        conn
        |> log_in("admin@iglesia.mx")
        |> put_connect_params(%{"timezone" => sent})
        |> live("/admin/onboarding")

      view |> element("#step-2") |> render_click()
      view |> element("#open-waha") |> render_click()

      view
      |> form("#waha-form", waha: %{waha_url: "https://waha.test", waha_api_key: "k"})
      |> render_submit()

      assert [%{timezone: ^expected}] = Ash.read!(Organization)
    end
  end

  defp public_url!(url) do
    Application.put_env(:reportes_cm, :public_url, url)
    on_exit(fn -> Application.delete_env(:reportes_cm, :public_url) end)
  end

  defp save_group(view),
    do: view |> form("#group-form", waha: %{report_chat_id: "111@g.us"}) |> render_submit()

  defp stub_waha(test, webhooks) do
    Req.Test.stub(ReportesCm.WhatsApp.Waha, fn conn ->
      case {conn.method, conn.request_path} do
        {"GET", "/api/sessions"} ->
          Req.Test.json(conn, [%{"name" => "default"}])

        {"GET", "/api/default/groups"} ->
          Req.Test.json(conn, %{"111@g.us" => %{}})

        {"GET", "/api/sessions/default"} ->
          Req.Test.json(conn, %{"config" => %{"webhooks" => webhooks, "noweb" => %{}}})

        {"PUT", path} ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test, {:put, path, Jason.decode!(body)})
          Req.Test.json(conn, %{"ok" => true})

        _ ->
          Req.Test.json(conn, [%{"id" => "111@g.us", "subject" => "Grupo"}])
      end
    end)
  end

  test "saving the group configures the webhook in WAHA from the public URL", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    ReportesCm.SetupFixtures.organization!(%{waha_session: "default"})
    public_url!("https://app.example.com")
    stub_waha(self(), [%{"url" => "https://otro.test/h"}])

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/onboarding")
    view |> element("#step-2") |> render_click()
    save_group(view)

    assert_receive {:put, "/api/sessions/default", %{"config" => config}}
    assert [ours, %{"url" => "https://otro.test/h"}] = config["webhooks"]
    assert ours["url"] == "https://app.example.com/webhooks/waha"
    assert ours["events"] == ["message"]
    assert is_binary(ours["hmac"]["key"]) and ours["hmac"]["key"] != ""
    assert config["noweb"] == %{}
    assert has_element?(view, "#panel-5")
  end

  test "a local address skips the webhook but still finishes the step", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    ReportesCm.SetupFixtures.organization!(%{waha_session: "default"})
    stub_waha(self(), [])

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/onboarding")
    view |> element("#step-2") |> render_click()
    save_group(view)

    refute_received {:put, _, _}
    assert has_element?(view, "#panel-5")
  end

  test "saving Church Metrics queues the history import instead of running it inline", %{
    conn: conn
  } do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    Req.Test.stub(ReportesCm.ChurchMetrics.Client, &Req.Test.json(&1, []))

    {:ok, view, _} = conn |> log_in("admin@iglesia.mx") |> live("/admin/onboarding")
    view |> element("#step-3") |> render_click()

    view
    |> form("#cm-form", cm: %{cm_email: "a@iglesia.mx", cm_api_key: "k"})
    |> render_submit()

    assert_enqueued(worker: ReportesCm.Reports.Workers.SyncHistory)
  end
end
