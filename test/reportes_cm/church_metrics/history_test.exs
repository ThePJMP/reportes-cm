defmodule ReportesCm.ChurchMetrics.HistoryTest do
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.ChurchMetrics.{Client, History}
  alias ReportesCm.Reports.CmRecord

  defp record(id, value, at \\ "2026-11-19T00:00:00.000Z") do
    %{
      "id" => id,
      "value" => value,
      "service_date_time" => at,
      "service_timezone" => "Bogota",
      "service_time_id" => 7,
      "week_reference" => 2967,
      "campus" => %{"id" => 518},
      "category" => %{"id" => 102}
    }
  end

  test "week_reference matches CM's Monday-based weeks" do
    assert History.week_reference(~D[2021-09-09]) == 2696
    assert History.week_reference(~D[2026-11-19]) == 2967
    assert History.week_reference(~D[2026-11-22]) == 2967
    assert History.week_reference(~D[2026-11-23]) == 2968
  end

  test "asks one request per week, stores records and is idempotent" do
    org = organization!()
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      query = URI.decode_query(conn.query_string)
      send(test_pid, {:week, query["week_reference"]})

      Req.Test.json(conn, [
        record(String.to_integer(query["week_reference"]) * 10, 12),
        %{"id" => 1, "value" => 3}
      ])
    end)

    assert History.default_since(~D[2026-11-23]) == ~D[2026-05-25]
    assert {:ok, 3} = History.sync(org, ~D[2026-11-10], ~D[2026-11-23])
    assert_received {:week, "2966"}
    assert_received {:week, "2968"}
    assert {:ok, 3} = History.sync(org, ~D[2026-11-10], ~D[2026-11-23])

    assert [%{campus_cm_id: 518, category_cm_id: 102, value: 12.0, timezone: "Bogota"} | _] =
             Ash.read!(CmRecord, authorize?: false)

    assert length(Ash.read!(CmRecord, authorize?: false)) == 3
  end

  test "records before the start date are not imported" do
    org = organization!()

    Req.Test.stub(Client, fn conn ->
      Req.Test.json(conn, [
        record(1, 5, "2026-06-06T23:00:00.000Z"),
        record(2, 6, "2026-06-07T00:00:00.000Z")
      ])
    end)

    assert {:ok, 1} = History.sync(org, ~D[2026-06-07], ~D[2026-06-07])
    assert [%{cm_id: 2}] = Ash.read!(CmRecord, authorize?: false)
  end

  test "an API error stops the sync and is returned" do
    org = organization!()
    Req.Test.stub(Client, &Plug.Conn.send_resp(&1, 401, "no"))
    assert {:error, :unauthorized} = History.sync(org, ~D[2026-11-10], ~D[2026-11-23])
  end
end
