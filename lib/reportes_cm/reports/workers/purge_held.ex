defmodule ReportesCm.Reports.Workers.PurgeHeld do
  @moduledoc "Cron diario: borra los mensajes retenidos de quien nunca fue autorizado (7 días)."
  use Oban.Worker, queue: :default, max_attempts: 1

  import Ecto.Query

  @days 7

  @impl Oban.Worker
  def perform(_job) do
    cutoff = DateTime.add(DateTime.utc_now(), -@days * 86_400)

    ReportesCm.Repo.delete_all(
      from r in "reports", where: r.status == "held" and r.inserted_at < ^cutoff
    )

    :ok
  end
end
