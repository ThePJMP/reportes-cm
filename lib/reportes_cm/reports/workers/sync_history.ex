defmodule ReportesCm.Reports.Workers.SyncHistory do
  @moduledoc """
  Mirrors the Church Metrics history locally. The daily cron fetches it all;
  after each publication (`recent: true`) only the latest weeks. Idempotent.
  """
  use Oban.Worker, queue: :default, max_attempts: 3, unique: [period: 300]

  alias ReportesCm.ChurchMetrics.History
  alias ReportesCm.Setup.Organization

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    since = if args["recent"], do: History.recent(), else: nil

    errors =
      for org <- Ash.read!(Organization, authorize?: false),
          org.cm_email,
          {:error, reason} <- [if(since, do: History.sync(org, since), else: History.sync(org))],
          do: reason

    if errors == [], do: :ok, else: {:error, hd(errors)}
  end
end
