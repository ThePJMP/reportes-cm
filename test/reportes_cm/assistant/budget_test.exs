defmodule ReportesCm.Assistant.BudgetTest do
  # Toca Application env: no async.
  use ReportesCm.DataCase, async: false

  alias ReportesCm.{Accounts, Assistant.Budget}

  @today ~D[2026-11-24]

  setup do
    old = Application.get_env(:reportes_cm, Budget)
    on_exit(fn -> Application.put_env(:reportes_cm, Budget, old || []) end)

    Application.put_env(:reportes_cm, Budget,
      global_monthly_tokens: 1_000,
      user_daily_questions: 30
    )

    %{user: Accounts.ensure_pastor!("p@iglesia.mx", "supersecreta1", [])}
  end

  test "under every limit is ok", %{user: u} do
    assert Budget.check(u, @today) == :ok
    Budget.record(u, 10, 5, @today)
    assert Budget.check(u, @today) == :ok
  end

  test "the 31st question of the day is refused", %{user: u} do
    for _ <- 1..30, do: Budget.record(u, 0, 0, @today)
    assert Budget.check(u, @today) == {:error, :user_daily}
    assert Budget.check(u, Date.add(@today, 1)) == :ok
  end

  test "an exhausted monthly pool refuses everyone", %{user: u} do
    Budget.record(u, 600, 400, @today)
    other = Accounts.ensure_pastor!("q@iglesia.mx", "supersecreta1", [])
    assert Budget.check(other, @today) == {:error, :global_monthly}
  end

  test "next month starts a fresh pool", %{user: u} do
    Budget.record(u, 600, 400, @today)
    assert Budget.check(u, ~D[2026-12-01]) == :ok
  end

  test "without configuration the monthly pool defaults to 1M tokens", %{user: u} do
    Application.put_env(:reportes_cm, Budget, [])
    assert Budget.config(:global_monthly_tokens) == 1_000_000
    assert Budget.check(u, @today) == :ok
  end
end
