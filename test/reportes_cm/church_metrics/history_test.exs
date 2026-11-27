defmodule ReportesCm.ChurchMetrics.HistoryTest do
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.ChurchMetrics.{Client, History}
  alias ReportesCm.Reports.{CmRecord, CmRecordChange}

  defp record(id, value, at \\ "2026-11-19T00:00:00.000Z", week \\ 2967) do
    %{
      "id" => id,
      "value" => value,
      "service_date_time" => at,
      "service_timezone" => "Bogota",
      "service_time_id" => 7,
      "week_reference" => week,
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

  # Regression: CM files a Thursday-evening ("Before Sunday") service one week above the plain
  # formula (2026-11-26 is week 2969; History.week_reference/1 says 2968). Run on Friday 11-27,
  # the sync must still reach the Thursday's records and notes, keyed by CM's own week.
  test "imports the newest Thursday's records and notes, filed one week above the formula" do
    org = organization!()
    assert History.week_reference(~D[2026-11-26]) == 2968

    Req.Test.stub(Client, fn conn ->
      week = URI.decode_query(conn.query_string)["week_reference"]

      cond do
        week != "2969" ->
          Req.Test.json(conn, [])

        conn.request_path =~ "notes" ->
          Req.Test.json(conn, [
            %{
              "id" => 90,
              "text" => "Thursday note",
              "campus" => %{"id" => 518},
              "service_date_time" => "2026-11-26T20:00:00.000Z",
              "week_reference" => 2969
            }
          ])

        true ->
          Req.Test.json(conn, [record(91, 12, "2026-11-26T20:00:00.000Z", 2969)])
      end
    end)

    assert {:ok, 1} = History.sync(org, ~D[2026-11-19], ~D[2026-11-27])
    assert [%{cm_id: 91, week_reference: 2969}] = Ash.read!(CmRecord, authorize?: false)

    assert [%{cm_id: 90, week_reference: 2969}] =
             Ash.read!(ReportesCm.Reports.CmNote, authorize?: false)
  end

  test "stores the notes CM has for each week, idempotently, and ignores empty ones" do
    org = organization!()

    Req.Test.stub(Client, fn conn ->
      if conn.request_path =~ "notes" do
        Req.Test.json(conn, [
          %{
            "id" => 77,
            "text" => "Thinking of taking a break",
            "campus" => %{"id" => 518},
            "service_date_time" => "2026-11-19T00:00:00.000Z",
            "week_reference" => 2967
          },
          %{
            "id" => 78,
            "text" => "",
            "campus_id" => 518,
            "service_date_time" => "2026-11-19T00:00:00.000Z"
          }
        ])
      else
        Req.Test.json(conn, [])
      end
    end)

    assert {:ok, 0} = History.sync(org, ~D[2026-11-19], ~D[2026-11-19])
    assert {:ok, 0} = History.sync(org, ~D[2026-11-19], ~D[2026-11-19])

    assert [
             %{
               cm_id: 77,
               campus_cm_id: 518,
               text: "Thinking of taking a break",
               week_reference: 2967
             }
           ] =
             Ash.read!(ReportesCm.Reports.CmNote, authorize?: false)
  end

  test "a failing notes request does not fail the records sync" do
    org = organization!()

    Req.Test.stub(Client, fn conn ->
      if conn.request_path =~ "notes",
        do: conn |> Plug.Conn.put_status(500) |> Req.Test.text("boom"),
        else: Req.Test.json(conn, [record(1, 12)])
    end)

    assert {:ok, 2} = History.sync(org, ~D[2026-11-19], ~D[2026-11-19])
  end

  test "asks one request per week, stores records and is idempotent" do
    org = organization!()
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      query = URI.decode_query(conn.query_string)
      send(test_pid, {:week, query["week_reference"]})

      Req.Test.json(conn, [
        record(
          String.to_integer(query["week_reference"]) * 10,
          12,
          "2026-11-19T00:00:00.000Z",
          String.to_integer(query["week_reference"])
        ),
        %{"id" => 1, "value" => 3}
      ])
    end)

    assert History.default_since(~D[2026-11-23]) == ~D[2026-05-25]
    assert {:ok, 4} = History.sync(org, ~D[2026-11-10], ~D[2026-11-23])
    assert_received {:week, "2966"}
    assert_received {:week, "2968"}
    # CM files Thursday services one week above the formula: the sync reads one week past today's
    assert_received {:week, "2969"}
    assert {:ok, 4} = History.sync(org, ~D[2026-11-10], ~D[2026-11-23])

    assert [%{campus_cm_id: 518, category_cm_id: 102, value: 12.0, timezone: "Bogota"} | _] =
             Ash.read!(CmRecord, authorize?: false)

    assert length(Ash.read!(CmRecord, authorize?: false)) == 4
  end

  test "records before the start date are not imported" do
    org = organization!()

    Req.Test.stub(Client, fn conn ->
      Req.Test.json(conn, [
        record(1, 5, "2026-06-06T23:00:00.000Z"),
        record(2, 6, "2026-06-07T00:00:00.000Z")
      ])
    end)

    # constant stub: both weeks read (the formula week and the one above) return the same rows
    assert {:ok, 2} = History.sync(org, ~D[2026-06-07], ~D[2026-06-07])
    assert [%{cm_id: 2}] = Ash.read!(CmRecord, authorize?: false)
  end

  test "an API error stops the sync and is returned" do
    org = organization!()
    Req.Test.stub(Client, &Plug.Conn.send_resp(&1, 401, "no"))
    assert {:error, :unauthorized} = History.sync(org, ~D[2026-11-10], ~D[2026-11-23])
  end

  describe "reconciliation" do
    defp stub_week(records), do: Req.Test.stub(Client, &Req.Test.json(&1, records))
    defp sync_week(org), do: History.sync(org, ~D[2026-11-16], ~D[2026-11-19])
    defp changes, do: Ash.read!(CmRecordChange, authorize?: false)

    test "a record CM no longer returns is removed and logged", %{} do
      org = organization!()
      stub_week([record(1, 5), record(2, 6)])
      assert {:ok, 4} = sync_week(org)

      stub_week([record(1, 5)])
      assert {:ok, 2} = sync_week(org)

      assert [%{cm_id: 1}] = Ash.read!(CmRecord, authorize?: false)
      assert [%{kind: :deleted, cm_id: 2, old_value: 6.0, new_value: nil}] = changes()
    end

    test "a changed value is updated and logged; an unchanged one logs nothing" do
      org = organization!()
      stub_week([record(1, 5), record(2, 6)])
      sync_week(org)

      stub_week([record(1, 5), record(2, 9)])
      sync_week(org)
      sync_week(org)

      assert [%{kind: :updated, cm_id: 2, old_value: 6.0, new_value: 9.0}] = changes()

      assert Enum.map(Ash.read!(CmRecord, authorize?: false), & &1.value) |> Enum.sort() == [
               5.0,
               9.0
             ]
    end

    test "an empty answer for a week with local records deletes nothing" do
      org = organization!()
      stub_week([record(1, 5)])
      sync_week(org)

      stub_week([])
      assert {:ok, 0} = sync_week(org)

      assert [%{cm_id: 1}] = Ash.read!(CmRecord, authorize?: false)
      assert changes() == []
    end

    test "an API error deletes nothing" do
      org = organization!()
      stub_week([record(1, 5)])
      sync_week(org)

      Req.Test.stub(Client, &Plug.Conn.send_resp(&1, 500, "x"))
      assert {:error, _} = sync_week(org)
      assert [%{cm_id: 1}] = Ash.read!(CmRecord, authorize?: false)
    end

    test "records before the start date are never deleted" do
      org = organization!()

      stub_week([
        record(1, 5, "2026-11-17T00:00:00.000Z"),
        record(2, 6, "2026-11-19T00:00:00.000Z")
      ])

      sync_week(org)

      stub_week([record(2, 6, "2026-11-19T00:00:00.000Z")])
      History.sync(org, ~D[2026-11-18], ~D[2026-11-19])

      assert [1, 2] =
               Ash.read!(CmRecord, authorize?: false) |> Enum.map(& &1.cm_id) |> Enum.sort()
    end
  end
end
