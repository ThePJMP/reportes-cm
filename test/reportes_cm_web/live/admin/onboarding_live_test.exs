defmodule ReportesCmWeb.Admin.OnboardingLiveTest do
  use ReportesCmWeb.ConnCase, async: false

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

  test "configures the webhook in WAHA with the stored secret", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    ReportesCm.SetupFixtures.organization!(%{waha_session: "default"})
    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/onboarding")
    test = self()

    Req.Test.stub(ReportesCm.WhatsApp.Waha, fn conn ->
      case conn.method do
        "GET" ->
          Req.Test.json(conn, %{
            "name" => "default",
            "config" => %{"webhooks" => [%{"url" => "https://otro.test/h"}], "noweb" => %{}}
          })

        "PUT" ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test, {:put, conn.request_path, Jason.decode!(body)})
          Req.Test.json(conn, %{"ok" => true})
      end
    end)

    view |> element("#step-4") |> render_click()
    assert has_element?(view, "#localhost-warning")

    view |> form("#public-form", public: %{base: "https://app.example.com"}) |> render_change()
    view |> element("#setup-webhook") |> render_click()

    assert_receive {:put, "/api/sessions/default", %{"config" => config}}
    assert [ours, %{"url" => "https://otro.test/h"}] = config["webhooks"]
    assert ours["url"] == "https://app.example.com/webhooks/waha"
    assert ours["events"] == ["message"]
    assert is_binary(ours["hmac"]["key"]) and ours["hmac"]["key"] != ""
    assert config["noweb"] == %{}
    assert has_element?(view, "#webhook-ok")
  end

  test "does not PUT when WAHA already has the same webhook", %{conn: conn} do
    Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    org = ReportesCm.SetupFixtures.organization!(%{waha_session: "default"})
    secret = "s3cret"

    {:ok, _} =
      org |> Ash.Changeset.for_update(:update, %{waha_webhook_secret: secret}) |> Ash.update()

    {:ok, view, _} = live(log_in(conn, "admin@iglesia.mx"), "/admin/onboarding")

    Req.Test.stub(ReportesCm.WhatsApp.Waha, fn conn ->
      "GET" = conn.method

      Req.Test.json(conn, %{
        "config" => %{
          "webhooks" => [
            %{
              "url" => "https://app.example.com/webhooks/waha",
              "events" => ["message"],
              "hmac" => %{"key" => secret}
            }
          ]
        }
      })
    end)

    view |> element("#step-4") |> render_click()
    view |> form("#public-form", public: %{base: "https://app.example.com"}) |> render_change()
    view |> element("#setup-webhook") |> render_click()

    assert has_element?(view, "#webhook-ok")
  end
end
