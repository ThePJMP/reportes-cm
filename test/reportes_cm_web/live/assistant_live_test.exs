defmodule ReportesCmWeb.AssistantLiveTest do
  use ReportesCmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ReportesCm.Assistant.Budget
  alias ReportesCm.AssistantFixtures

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

  defp stub_ask(fun) do
    Application.put_env(:reportes_cm, :assistant_ask, fun)
    on_exit(fn -> Application.delete_env(:reportes_cm, :assistant_ask) end)
  end

  test "without a session it redirects to sign-in", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/assistant")
  end

  test "a pastor asks and sees the answer; history persists", %{conn: conn} do
    AssistantFixtures.seed!()

    stub_ask(fn _actor, messages ->
      assert [%{role: :user, content: "¿Cómo va mi campus?"}] = messages
      {:ok, %{answer: "Norte va bien.", tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    conn = log_in(conn, "pastor@iglesia.mx")
    {:ok, view, _} = live(conn, "/assistant")

    view |> form("#assistant-form", %{"question" => "¿Cómo va mi campus?"}) |> render_submit()

    assert render_async(view) =~ "Norte va bien."
    assert has_element?(view, "#messages", "¿Cómo va mi campus?")
    refute has_element?(view, "#assistant-error")

    {:ok, view2, _} = live(conn, "/assistant")
    assert has_element?(view2, "#messages", "Norte va bien.")
  end

  test "exhausted budget shows the error without calling the model", %{conn: conn} do
    %{pastor: pastor} = AssistantFixtures.seed!()
    Budget.record(pastor, 10_000_000, 10_000_000)

    stub_ask(fn actor, messages ->
      ReportesCm.Assistant.Agent.ask(actor, messages,
        runner: fn _, _ -> flunk("no debe llamar al modelo") end,
        api_key: "k"
      )
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    view |> form("#assistant-form", %{"question" => "hola"}) |> render_submit()
    render_async(view)

    assert has_element?(view, "#assistant-error")
  end

  test "a pastor does not see the admin menu", %{conn: conn} do
    AssistantFixtures.seed!()
    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    refute has_element?(view, "#nav-leaders")
  end
end
