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

    assert List.flatten(ids) == ["step-0", "step-1", "step-3", "step-2", "step-5"]
    # Without WhatsApp configured the step is a choice; the form appears only on request.
    view |> element("#step-2") |> render_click()
    refute has_element?(view, "#waha-form")
    view |> element("#skip-optional") |> render_click()
    assert has_element?(view, "#panel-5")

    view |> element("#step-2") |> render_click()
    view |> element("#open-waha") |> render_click()
    assert has_element?(view, "#waha-form")
  end

  test "everything configured: the wizard opens at Done and the summary lists only what is missing",
       %{
         conn: conn
       } do
    org = SetupFixtures.organization!()
    SetupFixtures.campus!(org, %{cm_id: 1, name: "Cancún"})

    {:ok, view, _} = live(conn, "/admin/onboarding")

    assert has_element?(view, "#panel-5")
    # Church Metrics and WhatsApp are done, so only the missing Claude key is listed.
    assert has_element?(view, "#summary li", "Claude")
    refute has_element?(view, "#summary li", "WhatsApp")
    refute has_element?(view, "#summary li", "Church Metrics")
    assert has_element?(view, "#open-assistant")
  end
end
