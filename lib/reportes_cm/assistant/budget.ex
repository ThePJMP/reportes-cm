defmodule ReportesCm.Assistant.Budget do
  @moduledoc """
  Topes de consumo del asistente. Config en `config :reportes_cm, #{inspect(__MODULE__)}`:
  `user_daily_questions` (30), `iteration_cap` (4), `question_input_tokens` (40_000) y
  `global_monthly_tokens` (sin default: sin él el asistente queda apagado).
  """
  require Ash.Query

  alias ReportesCm.Assistant.Usage

  @defaults [user_daily_questions: 30, iteration_cap: 4, question_input_tokens: 40_000]

  def config(key), do: Keyword.get(config(), key)

  defp config do
    Keyword.merge(@defaults, Application.get_env(:reportes_cm, __MODULE__, []))
  end

  @doc "`:ok` o `{:error, :user_daily | :global_monthly}`."
  def check(user, today \\ Date.utc_today()) do
    month_start = Date.beginning_of_month(today)

    cond do
      !config(:global_monthly_tokens) -> {:error, :global_monthly}
      tokens_since(month_start) >= config(:global_monthly_tokens) -> {:error, :global_monthly}
      questions_today(user, today) >= config(:user_daily_questions) -> {:error, :user_daily}
      true -> :ok
    end
  end

  @doc "Suma una pregunta y sus tokens al consumo del día."
  def record(user, input_tokens, output_tokens, today \\ Date.utc_today()) do
    row = Ash.create!(Usage, %{user_id: user.id, day: today}, action: :touch, authorize?: false)
    row = Ash.get!(Usage, row.id, authorize?: false)

    row
    |> Ash.Changeset.for_update(:add, %{
      input_tokens: input_tokens || 0,
      output_tokens: output_tokens || 0
    })
    |> Ash.update!(authorize?: false)

    :ok
  end

  defp questions_today(user, day) do
    Usage
    |> Ash.Query.filter(user_id == ^user.id and day == ^day)
    |> Ash.sum!(:questions, authorize?: false) || 0
  end

  defp tokens_since(from) do
    rows = Usage |> Ash.Query.filter(day >= ^from) |> Ash.read!(authorize?: false)
    Enum.sum(Enum.map(rows, &(&1.input_tokens + &1.output_tokens)))
  end
end
