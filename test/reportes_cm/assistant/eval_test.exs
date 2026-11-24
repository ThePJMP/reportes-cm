defmodule ReportesCm.Assistant.EvalTest do
  # Evaluation against the real model (costs money): `mix assistant.eval` with ANTHROPIC_API_KEY.
  use ReportesCm.DataCase, async: false
  @moduletag :eval
  @moduletag timeout: 900_000

  alias ReportesCm.Assistant.{Agent, Budget}

  @questions elem(Code.eval_file("test/assistant/evals/questions.exs"), 0)

  defp norm(s),
    do: s |> String.downcase() |> String.normalize(:nfd) |> String.replace(~r/\p{Mn}/u, "")

  defp has?(text, needle), do: String.contains?(text, norm(needle))

  defp passes?(q, answer, called) do
    a = norm(answer)

    Enum.all?([
      q[:tools_any] in [nil, []] or Enum.any?(q.tools_any, &(&1 in called)),
      Enum.all?(q[:contains] || [], &has?(a, &1)),
      q[:any] in [nil, []] or Enum.any?(q.any, &has?(a, &1)),
      not Enum.any?(q[:not] || [], &has?(a, &1))
    ])
  end

  test "provisional question set" do
    Application.put_env(:reportes_cm, Budget,
      global_monthly_tokens: 10_000_000,
      user_daily_questions: 1_000
    )

    users = ReportesCm.AssistantFixtures.seed!()
    key = System.fetch_env!("ANTHROPIC_API_KEY")

    results =
      for q <- @questions do
        {:ok, out} =
          Agent.ask(users[q.as], [%{role: :user, content: q.q}],
            api_key: key,
            runner: &AshAi.ToolLoop.run/2
          )

        called = Enum.map(out.tool_calls, &String.to_existing_atom(&1.name))
        ok? = passes?(q, out.answer, called)
        IO.puts("#{if ok?, do: "OK  ", else: "FAIL"} [#{q.as}] #{q.q}")

        unless ok?,
          do:
            IO.puts(
              "     herramientas=#{inspect(called)} respuesta=#{String.slice(out.answer, 0, 160)}"
            )

        {ok?, out.usage}
      end

    passed = Enum.count(results, &elem(&1, 0))
    in_tok = results |> Enum.map(&elem(&1, 1).input) |> Enum.sum()
    out_tok = results |> Enum.map(&elem(&1, 1).output) |> Enum.sum()

    IO.puts(
      "\nRESULTADO: #{passed}/#{length(results)}  tokens: #{in_tok} entrada, #{out_tok} salida"
    )

    assert passed / length(results) >= 0.6
  end
end
