defmodule ReportesCm.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    ReportesCm.AI.Anthropic.validate_config!()

    children = [
      ReportesCmWeb.Telemetry,
      ReportesCm.Repo,
      {Oban,
       AshOban.config(
         Application.fetch_env!(:reportes_cm, :ash_domains),
         Application.fetch_env!(:reportes_cm, Oban)
       )},
      # Start a worker by calling: ReportesCm.Worker.start_link(arg)
      # {ReportesCm.Worker, arg},
      # Start to serve requests, typically the last entry
      {DNSCluster, query: Application.get_env(:reportes_cm, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: ReportesCm.PubSub},
      ReportesCmWeb.Endpoint,
      {AshAuthentication.Supervisor, [otp_app: :reportes_cm]}
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: ReportesCm.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    ReportesCmWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
