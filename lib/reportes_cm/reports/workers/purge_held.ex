defmodule ReportesCm.Reports.Workers.PurgeHeld do
  @moduledoc "Daily cron: deletes held messages from anyone never authorized (7 days)."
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
