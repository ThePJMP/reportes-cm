import Config

config :reportes_cm, Oban, testing: :manual
config :reportes_cm, token_signing_secret: "Jc9dioPqnphGf5I8BOPLzA32RhX8Og7c"
config :bcrypt_elixir, log_rounds: 1

config :ash,
  policies: [show_policy_breakdowns?: true],
  keyset_signing_secret: "DFvcSGTApwPUqSPjhgPFsgpBINB47tVnt6AowMva83U",
  disable_async?: true

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :reportes_cm, ReportesCm.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  # Postgres local con template1 en SQL_ASCII: crear las bases desde template0 en UTF8.
  template: "template0",
  encoding: "UTF8",
  database: "reportes_cm_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  # Live evals (`mix assistant.eval`) hold one sandbox connection for minutes.
  ownership_timeout: 1_800_000,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :reportes_cm, ReportesCmWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "d/tk9bNNxk8o000KDj9NwjLvtoivJxmOzbZMfDdh6QDV29B4/P5arcjlhtaTOh7p",
  server: false

# In test we don't send emails
config :reportes_cm, ReportesCm.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# SG Attendance Bot: ningún test sale a la red. Cada cliente HTTP usa un stub de
# `Req.Test` con su propio nombre.
config :reportes_cm, ReportesCm.ChurchMetrics.Client,
  req_options: [plug: {Req.Test, ReportesCm.ChurchMetrics.Client}]

config :reportes_cm, ReportesCm.WhatsApp.Waha,
  req_options: [plug: {Req.Test, ReportesCm.WhatsApp.Waha}]

config :reportes_cm, ReportesCm.AI.Anthropic,
  api_key: "sk-test",
  model: "claude-sonnet-5",
  req_options: [plug: {Req.Test, ReportesCm.AI.Anthropic}]

config :reportes_cm,
  assistant_runner: fn _context, _opts ->
    raise "Agent.ask sin :runner en test: pasa un runner falso (o :runner explícito en evals)"
  end

config :reportes_cm, ReportesCm.Vault, key: "XID6egXZIfYlUUSHkLvIdhjZz8XDTu9qj8blpuCFgf4="

config :reportes_cm, ReportesCm.Storage,
  root: Path.join(System.tmp_dir!(), "reportes_cm_test_storage")
