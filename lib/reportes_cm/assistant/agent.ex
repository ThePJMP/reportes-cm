defmodule ReportesCm.Assistant.Agent do
  @moduledoc """
  Un solo agente, dos modos (ver `Prompt`). Corre `AshAi.ToolLoop` con las herramientas de
  `ReportesCm.Assistant`, el usuario como actor y los topes de `Budget`.

  shortcut: el tope de tokens de entrada por pregunta (`Budget.config(:question_input_tokens)`)
  se aplica indirectamente con `iteration_cap`; añadir un corte por tokens si hace falta.
  """
  require Logger

  alias ReportesCm.AI.Anthropic
  alias ReportesCm.Assistant.{Budget, Prompt}
  alias ReqLLM.Context

  @tools ~w(network_status campus_health weekly_series recent_reports declining_campuses missing_reports)a

  @doc """
  `messages`: `[%{role: :user | :assistant, content: String.t()}]`. Opciones de prueba:
  `:runner` (por defecto `AshAi.ToolLoop.run/2`) y `:api_key`.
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

      runner.(context(actor, messages), loop_opts) |> finish(actor)
    end
  end

  # Without WhatsApp and without any stored report there are no report texts to read.
  defp tools do
    org = ReportesCm.Setup.Organization |> Ash.read!(authorize?: false) |> List.first()

    if ReportesCm.Setup.Organization.whatsapp?(org) or
         Ash.exists?(ReportesCm.Reports.Report, authorize?: false),
       do: @tools,
       else: @tools -- [:recent_reports]
  end

  # En test se reemplaza por uno que falla: ningún test debe llegar al modelo real sin pedirlo.
  defp default_runner,
    do: Application.get_env(:reportes_cm, :assistant_runner, &AshAi.ToolLoop.run/2)

  defp present(key) when is_binary(key) and key != "", do: {:ok, key}
  defp present(_), do: {:error, {:anthropic, :no_api_key}}

  defp context(actor, messages) do
    [Context.system(Prompt.system(actor)) | Enum.map(messages, &message/1)]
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
