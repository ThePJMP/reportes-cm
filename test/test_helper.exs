# `:live` calls the real Claude (see extractor_live_test.exs): `mix test --only live`.
ExUnit.start(exclude: [:live, :eval])
Ecto.Adapters.SQL.Sandbox.mode(ReportesCm.Repo, :manual)
