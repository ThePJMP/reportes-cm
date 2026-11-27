defmodule ReportesCm.Assistant.AgentTest do
  # Toca Application env (Budget): no async.
  use ReportesCm.DataCase, async: false

  alias ReportesCm.{Accounts, Assistant.Agent, Assistant.Budget, Assistant.Usage}
  alias ReqLLM.Message

  setup do
    old = Application.get_env(:reportes_cm, Budget)
    on_exit(fn -> Application.put_env(:reportes_cm, Budget, old || []) end)
    Application.put_env(:reportes_cm, Budget, global_monthly_tokens: 1_000_000)
    %{user: Accounts.ensure_pastor!("p@iglesia.mx", "supersecreta1", [])}
  end

  defp runner(test_pid, reply) do
    fn messages, opts ->
      send(test_pid, {:ran, messages, opts})
      reply
    end
  end

  defp result(text \\ "Todo bien") do
    {:ok,
     %AshAi.ToolLoop.Result{
       messages: [],
       final_text: text,
       iterations: 2,
       tool_calls_made: [%{id: "t1", name: "network_status", arguments: %{}}],
       usage: %{input_tokens: 120, output_tokens: 30}
     }}
  end

  test "runs the loop with a system prompt, the nine tools, the actor and the iteration cap", %{
    user: u
  } do
    ReportesCm.SetupFixtures.organization!()
    r = runner(self(), result())

    assert {:ok, out} =
             Agent.ask(u, [%{role: :user, content: "¿Cómo va la red?"}], runner: r, api_key: "k")

    assert out.answer == "Todo bien"
    assert [%{name: "network_status"}] = out.tool_calls
    assert out.usage == %{input: 120, output: 30}

    assert_received {:ran, [%Message{role: :system}, %Message{role: :user}], opts}
    assert opts[:actor].id == u.id
    assert opts[:max_iterations] == 4

    assert Enum.sort(opts[:tools]) ==
             Enum.sort(
               ~w(network_overview network_trend network_status campus_health weekly_series recent_reports declining_campuses missing_reports categories)a
             )

    assert opts[:req_llm_opts][:api_key] == "k"
    assert opts[:model] =~ "anthropic:"
  end

  test "records the question and its tokens", %{user: u} do
    {:ok, _} =
      Agent.ask(u, [%{role: :user, content: "hola"}],
        runner: runner(self(), result()),
        api_key: "k"
      )

    [row] = Ash.read!(Usage, authorize?: false)
    assert {row.questions, row.input_tokens, row.output_tokens} == {1, 120, 30}
  end

  test "iteration cap and provider failures become tagged errors", %{user: u} do
    q = [%{role: :user, content: "hola"}]

    assert {:error, :iteration_cap} =
             Agent.ask(u, q,
               runner: runner(self(), {:error, :max_iterations_reached}),
               api_key: "k"
             )

    assert {:error, {:anthropic, :boom}} =
             Agent.ask(u, q, runner: runner(self(), {:error, :boom}), api_key: "k")
  end

  test "without a runner the test env refuses to reach the real model", %{user: u} do
    assert_raise RuntimeError, ~r/sin :runner/, fn ->
      Agent.ask(u, [%{role: :user, content: "hola"}], api_key: "k")
    end
  end

  test "a missing API key is a readable error and does not call the model", %{user: u} do
    assert {:error, {:anthropic, :no_api_key}} =
             Agent.ask(u, [%{role: :user, content: "hola"}],
               runner: runner(self(), result()),
               api_key: nil
             )

    refute_received {:ran, _, _}
  end

  test "the language option reaches the system prompt", %{user: u} do
    me = self()

    runner = fn ctx, _ ->
      send(me, {:ctx, ctx})
      {:ok, %{final_text: "ok", tool_calls_made: [], usage: %{}}}
    end

    Agent.ask(u, [%{role: :user, content: "How is the network?"}],
      runner: runner,
      api_key: "k",
      language: "es"
    )

    assert_receive {:ctx, [sys | _]}
    assert Enum.map_join(sys.content, &Map.get(&1, :text, "")) =~ "interface language is Spanish"
  end
end
