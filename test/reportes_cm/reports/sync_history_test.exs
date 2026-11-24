defmodule ReportesCm.Reports.SyncHistoryTest do
  use ReportesCm.DataCase, async: false
  use Oban.Testing, repo: ReportesCm.Repo

  alias ReportesCm.Reports.Workers.SyncHistory

  test "with no organizations holding CM credentials it does nothing" do
    assert :ok = perform_job(SyncHistory, %{})
  end
end
