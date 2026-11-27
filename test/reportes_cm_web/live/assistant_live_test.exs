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

    stub_ask(fn _actor, messages, _opts ->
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

  test "a normal installation shows no demo notices", %{conn: conn} do
    AssistantFixtures.seed!()
    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    refute has_element?(view, "#demo-ai-notice")
    refute has_element?(view, "#demo-badge")
  end

  test "the welcome state introduces AIde and its answers are authored by AIde", %{conn: conn} do
    AssistantFixtures.seed!()

    stub_ask(fn _actor, _messages, _opts ->
      {:ok, %{answer: "Norte va bien.", tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")

    assert has_element?(view, "#aide-welcome", "AIde")
    assert has_element?(view, "#suggested-questions")

    view |> form("#assistant-form", %{"question" => "hola"}) |> render_submit()
    render_async(view)

    refute has_element?(view, "#aide-welcome")
    assert has_element?(view, "#messages .chat-header", "AIde")
  end

  test "the UI locale is passed to the agent as the response language", %{conn: conn} do
    AssistantFixtures.seed!()
    me = self()

    stub_ask(fn _actor, _messages, opts ->
      send(me, {:opts, opts})
      {:ok, %{answer: "ok", tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    view |> form("#assistant-form", %{"question" => "How are we?"}) |> render_submit()
    render_async(view)

    assert_receive {:opts, opts}
    assert opts[:language] in ["en", "es"]
    assert opts[:language] == ReportesCm.Setup.language()
  end

  test "an empty conversation offers suggested questions; clicking one asks it", %{conn: conn} do
    AssistantFixtures.seed!()
    test_pid = self()

    stub_ask(fn _actor, messages, _opts ->
      send(test_pid, {:asked, List.last(messages).content})
      {:ok, %{answer: "ok", tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    assert has_element?(view, "#suggested-questions button", "")

    view |> element("#suggested-question-0") |> render_click()
    assert_receive {:asked, asked}
    assert asked != ""
    render_async(view)

    # Once the conversation starts the suggestions give way to it.
    refute has_element?(view, "#suggested-questions")
  end

  test "exhausted budget shows the error without calling the model", %{conn: conn} do
    %{pastor: pastor} = AssistantFixtures.seed!()
    Budget.record(pastor, 10_000_000, 10_000_000)

    stub_ask(fn actor, messages, _opts ->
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

  test "tables and charts in answers render as elements", %{conn: conn} do
    AssistantFixtures.seed!()

    answer =
      "Resumen\n\n| Semana | Total |\n|---|---|\n| 16 nov | **704** |\n\n```chart\n9 nov | 847\n16 nov | 704\n```"

    stub_ask(fn _, _, _ ->
      {:ok, %{answer: answer, tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    view |> form("#assistant-form", %{"question" => "tabla"}) |> render_submit()
    render_async(view)

    assert has_element?(view, "#messages table th", "Semana")
    assert has_element?(view, "#messages table td strong", "704")
    assert has_element?(view, "#messages div[style='width: 100.0%']")
    assert has_element?(view, "#messages div[style^='width: 83']")
  end

  test "stats blocks render as tiles, negatives flagged", %{conn: conn} do
    AssistantFixtures.seed!()

    answer = "Bajó.\n\n```stats\nEsta semana | $717 | MXN\nCambio | -15.8% | -$135\n```"

    stub_ask(fn _, _, _ ->
      {:ok, %{answer: answer, tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    view |> form("#assistant-form", %{"question" => "compara"}) |> render_submit()
    render_async(view)

    assert has_element?(view, "#messages .text-2xl", "$717")
    assert has_element?(view, "#messages .text-2xl.text-error", "-15.8%")
  end

  test "table: numbers aligned, negatives red, % bars, long tables collapse", %{conn: conn} do
    AssistantFixtures.seed!()

    rows = for n <- 1..7, do: "| Campus #{n} | #{n * 2} | -#{n}.0% |"
    answer = Enum.join(["| Campus | Asistencia | % caída |", "|---|---|---|" | rows], "\n")

    stub_ask(fn _, _, _ ->
      {:ok, %{answer: answer, tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    view |> form("#assistant-form", %{"question" => "tabla"}) |> render_submit()
    render_async(view)

    assert has_element?(view, "#messages td.text-right.text-error", "-1.0%")
    assert has_element?(view, "#messages td span.bg-error\\/40")
    assert has_element?(view, "#messages tr.hidden", "Campus 6")
    assert has_element?(view, "#messages button[id$='-toggle']", "Show all 7 rows")
    refute has_element?(view, "#messages td.text-right", "Campus 1")
  end

  test "follow-up chips appear under the last answer and send the question", %{conn: conn} do
    AssistantFixtures.seed!()
    answer = "Bajó.\n\n```next\n- ¿Y por campus?\nCompara con el mes pasado\n```"

    stub_ask(fn _, _, _ ->
      {:ok, %{answer: answer, tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    view |> form("#assistant-form", %{"question" => "hola"}) |> render_submit()
    render_async(view)

    assert has_element?(view, "#next-question-0", "¿Y por campus?")
    assert has_element?(view, "#next-question-1", "Compara con el mes pasado")
    refute has_element?(view, "#messages", "```next")

    view |> element("#next-question-0") |> render_click()
    render_async(view)
    assert has_element?(view, "#messages", "¿Y por campus?")
  end

  test "table rows longer than the header keep their extra cells", %{conn: conn} do
    AssistantFixtures.seed!()
    answer = "| A | B |\n|---|---|\n| uno | 2 | extra |"

    stub_ask(fn _, _, _ ->
      {:ok, %{answer: answer, tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    view |> form("#assistant-form", %{"question" => "tabla"}) |> render_submit()
    render_async(view)

    assert has_element?(view, "#messages td", "extra")
  end

  test "stop cancels the question, restores the text and still counts it", %{conn: conn} do
    AssistantFixtures.seed!()
    stub_ask(fn _, _, _ -> Process.sleep(:infinity) end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    view |> form("#assistant-form", %{"question" => "tarda mucho"}) |> render_submit()
    assert has_element?(view, "#assistant-pending")

    view |> element("#assistant-cancel") |> render_click()

    refute has_element?(view, "#assistant-pending")
    refute has_element?(view, "#assistant-error")
    assert has_element?(view, "#assistant-send")
    refute has_element?(view, "#messages", "tarda mucho")
    assert has_element?(view, "#assistant-question[value='tarda mucho']")

    usage = ReportesCm.Assistant.Usage |> Ash.read!(authorize?: false)
    assert usage |> Enum.map(& &1.questions) |> Enum.sum() == 1
  end

  test "new conversation clears the history", %{conn: conn} do
    AssistantFixtures.seed!()

    stub_ask(fn _, _, _ ->
      {:ok, %{answer: "hola", tool_calls: [], usage: %{input: 1, output: 1}}}
    end)

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    view |> form("#assistant-form", %{"question" => "hola"}) |> render_submit()
    render_async(view)

    view |> element("#assistant-new") |> render_click()
    refute has_element?(view, "#assistant-new")

    {:ok, view, _} = live(log_in(conn, "pastor@iglesia.mx"), "/assistant")
    refute has_element?(view, "#assistant-new")
  end
end
