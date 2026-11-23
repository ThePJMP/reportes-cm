defmodule ReportesCm.Reports.Workers.SyncHistory do
  @moduledoc """
  Refleja el historial de Church Metrics en local. Corre una vez al día (cron) y
  tras cada publicación del bot; el sync es idempotente.
  """
  use Oban.Worker, queue: :default, max_attempts: 3, unique: [period: 300]

  alias ReportesCm.ChurchMetrics.History
  alias ReportesCm.Setup.Organization

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    errors =
      for org <- Ash.read!(Organization, authorize?: false),
          org.cm_email,
          {:error, reason} <- [History.sync(org)],
          do: reason

    if errors == [], do: :ok, else: {:error, hd(errors)}
  end
end
