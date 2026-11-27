defmodule ReportesCm.Reports.SyncHistoryTest do
  use ReportesCm.DataCase, async: false
  use Oban.Testing, repo: ReportesCm.Repo

  alias ReportesCm.Reports.Workers.SyncHistory

  test "with no organizations holding CM credentials it does nothing" do
    assert :ok = perform_job(SyncHistory, %{})
  end

  test "a partial pass (weeks) never counts as the full import" do
    Oban.insert!(SyncHistory.new(%{weeks: 2}))
    assert SyncHistory.status() == :idle

    Oban.insert!(SyncHistory.new(%{}))
    assert SyncHistory.status() == :importing
  end

  test "weeks only reads that many weeks back" do
    org = ReportesCm.SetupFixtures.organization!()
    Ash.update!(org, %{cm_email: "a@b.mx", cm_api_key: "k"}, action: :update, authorize?: false)
    test_pid = self()

    Req.Test.stub(ReportesCm.ChurchMetrics.Client, fn conn ->
      if conn.request_path =~ "records",
        do: send(test_pid, {:week, URI.decode_query(conn.query_string)["week_reference"]})

      Req.Test.json(conn, [])
    end)

    assert :ok = perform_job(SyncHistory, %{weeks: 2})

    # 2 weeks back + the current one + the one CM files Thursday services under
    weeks =
      for _ <- 1..4,
          do:
            (
              assert_received({:week, w})
              w
            )

    assert length(weeks) == 4
    refute_received {:week, _}
  end
end
