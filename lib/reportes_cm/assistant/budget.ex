defmodule ReportesCm.Assistant.Budget do
  @moduledoc """
  Assistant usage limits. Config in `config :reportes_cm, #{inspect(__MODULE__)}`:
  `user_daily_questions` (30), `iteration_cap` (4), `question_input_tokens` (40_000) and
  `global_monthly_tokens` (1_000_000; the admin can change it in Settings).
  """
  require Ash.Query

  alias ReportesCm.Assistant.Usage

  @defaults [
    user_daily_questions: 30,
    iteration_cap: 4,
    question_input_tokens: 40_000,
    global_monthly_tokens: 1_000_000
  ]

  # Demo visitors: a few questions each and a small shared cap (env still wins).
  @demo [user_daily_questions: 8, global_monthly_tokens: 300_000]

  def config(key), do: Keyword.get(config(), key)

  defp config do
    if ReportesCm.Demo.Mode.enabled?() do
      @defaults
      |> Keyword.merge(@demo)
      |> Keyword.merge(Application.get_env(:reportes_cm, __MODULE__, []))
    else
      @defaults
      |> Keyword.merge(Application.get_env(:reportes_cm, __MODULE__, []))
      |> Keyword.merge(from_settings())
    end
  end

  # Limits set by the admin in the UI win over config/env.
  defp from_settings do
    case ReportesCm.Setup.Settings.current() do
      nil ->
        []

      row ->
        Enum.reject(
          Map.take(row, [:global_monthly_tokens, :user_daily_questions]),
          &is_nil(elem(&1, 1))
        )
    end
  end

  @doc "`:ok` o `{:error, :user_daily | :global_monthly}`."
  def check(user, today \\ Date.utc_today()) do
    month_start = Date.beginning_of_month(today)

    cond do
      tokens_since(month_start) >= config(:global_monthly_tokens) -> {:error, :global_monthly}
      questions_today(user, today) >= config(:user_daily_questions) -> {:error, :user_daily}
      true -> :ok
    end
  end

  @doc "Questions the user may still ask today (for the demo notice)."
  def questions_left(user, today \\ Date.utc_today()),
    do: max(config(:user_daily_questions) - questions_today(user, today), 0)

  @doc "Adds a question and its tokens to the day's usage."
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
