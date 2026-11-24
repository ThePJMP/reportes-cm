defmodule ReportesCm.Reports.SyncHistoryTest do
  use ReportesCm.DataCase, async: false
  use Oban.Testing, repo: ReportesCm.Repo

  alias ReportesCm.Reports.Workers.SyncHistory

  test "sin organizaciones con credenciales de CM no hace nada" do
    assert :ok = perform_job(SyncHistory, %{})
  end
end
