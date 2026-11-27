defmodule ReportesCm.Assistant.Agent do
  @moduledoc """
  A single agent, two modes (see `Prompt`). Runs `AshAi.ToolLoop` with the tools of
  `ReportesCm.Assistant`, the user as actor and the `Budget` caps.

  shortcut: the per-question input token cap (`Budget.config(:question_input_tokens)`)
  is enforced indirectly through `iteration_cap`; add a token cutoff if needed.
  """
  require Logger

  alias ReportesCm.AI.Anthropic
  alias ReportesCm.Assistant.{Budget, Prompt}
  alias ReqLLM.Context

  @tools ~w(network_overview network_trend network_status campus_health weekly_series recent_reports declining_campuses missing_reports categories)a

  @doc """
  `messages`: `[%{role: :user | :assistant, content: String.t()}]`. Opciones de prueba:
  `:runner` (por defecto `AshAi.ToolLoop.run/2`), `:api_key` y `:language` ("en" | "es"; por defecto el idioma de la organización).
  """
  def ask(actor, messages, opts \\ []) do
    runner = Keyword.get_lazy(opts, :runner, &default_runner/0)
    key = if Keyword.has_key?(opts, :api_key), do: opts[:api_key], else: Anthropic.api_key()

    with :ok <- Budget.check(actor),
         {:ok, key} <- present(key) do
      loop_opts = [
        otp_app: :reportes_cm,
        tools: tools(),
        actor: actor,
        model: "anthropic:" <> Anthropic.model(),
        req_llm_opts: [api_key: key],
        max_iterations: Budget.config(:iteration_cap)
      ]

      runner.(context(actor, messages, opts[:language]), loop_opts) |> finish(actor)
    end
  end

  defp tools, do: @tools

  # In test it is replaced by one that fails: no test may reach the real model unasked.
  defp default_runner,
    do: Application.get_env(:reportes_cm, :assistant_runner, &AshAi.ToolLoop.run/2)

  defp present(key) when is_binary(key) and key != "", do: {:ok, key}
  defp present(_), do: {:error, {:anthropic, :no_api_key}}

  defp context(actor, messages, language) do
    prompt_opts = if language, do: [language: language], else: []
    [Context.system(Prompt.system(actor, prompt_opts)) | Enum.map(messages, &message/1)]
  end

  defp message(%{role: :user, content: c}), do: Context.user(c)
  defp message(%{role: :assistant, content: c}), do: Context.assistant(c)

  defp finish({:ok, res}, actor) do
    input = res.usage[:input_tokens] || 0
    output = res.usage[:output_tokens] || 0
    Budget.record(actor, input, output)

    for call <- res.tool_calls_made do
      Logger.info(
        "asistente: usuario=#{actor.id} herramienta=#{call.name} args=#{inspect(call.arguments)}"
      )
    end

    {:ok,
     %{
       answer: res.final_text,
       tool_calls: res.tool_calls_made,
       usage: %{input: input, output: output}
     }}
  end

  defp finish({:error, :max_iterations_reached}, _), do: {:error, :iteration_cap}
  defp finish({:error, reason}, _), do: {:error, {:anthropic, reason}}
end
