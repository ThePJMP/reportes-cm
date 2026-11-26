defmodule ReportesCm.MetricsBaselineTest do
  @moduledoc """
  Phase 0 baseline (docs/superpowers/plans/2026-11-26-ministry-intelligence-assistant.md).

  Characterization of the metrics engine and assistant queries with synthetic data. Tests
  tagged `KNOWN ISSUE` pin behavior a later phase intends to change; phases 1A and 1B turned the
  other ones into regression tests. When a later phase fixes a known issue, its assertion here
  must be updated deliberately, not silently.
  """
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.{Accounts, Metrics, Overview}
  alias ReportesCm.Assistant.Queries
  alias ReportesCm.Reports.CmRecord

  # Last complete week used throughout (Monday). Org time zone is America/Cancun (UTC-5, no DST).
  @m ~D[2026-11-16]

  defp rec!(org, campus, cat, %DateTime{} = at, value) do
    CmRecord
    |> Ash.Changeset.for_create(:upsert, %{
      organization_id: org.id,
      cm_id: System.unique_integer([:positive]),
      campus_cm_id: campus,
      category_cm_id: cat,
      service_at: at,
      value: value
    })
    |> Ash.create!(authorize?: false)
  end

  # Thursday 15:00 UTC of the week `weeks_ago` weeks before @m.
  defp thu(weeks_ago), do: DateTime.new!(Date.add(@m, -7 * weeks_ago + 3), ~T[15:00:00])

  setup do
    org = organization!()
    category!(org, %{cm_id: 101, name: "Attendance", metric: :suma})
    category!(org, %{cm_id: 103, name: "Guests", metric: :none})
    category!(org, %{cm_id: 200, name: "Offerings", format: "currency", kind: "Money"})

    for {id, name} <- [{1, "A"}, {2, "B"}, {3, "C"}, {4, "D"}],
        do: campus!(org, %{cm_id: id, name: name})

    %{org: org, admin: Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")}
  end

  describe "categories" do
    test "an independent category answers with its recorded value, not attendance",
         %{org: org, admin: admin} do
      rec!(org, 1, 101, thu(0), 30)
      rec!(org, 1, 103, thu(0), 3)

      {:ok, net} = Queries.network_status(admin, @m, "Guests")
      assert net.category_total.total == 3
      assert net.totals.asistencia == 30

      {:ok, %{weeks: [w | _]}} = Queries.weekly_series(admin, "A", 4, "Guests", @m)
      assert w.asistencia == 3

      # The default series is attendance: it is not fed by the independent category.
      {:ok, %{weeks: [w | _]}} = Queries.weekly_series(admin, "A", 4, nil, @m)
      assert w.asistencia == 30
    end

    test "an independent-only week is neither a captured week nor an attendance row", %{
      org: org,
      admin: admin
    } do
      rec!(org, 1, 101, thu(1), 30)
      rec!(org, 1, 103, thu(0), 3)

      {:ok, net} = Queries.network_status(admin, @m, nil)
      assert net.sin_datos
      assert "A" in elem(Queries.missing_reports(admin, @m), 1).campuses

      {:ok, %{weeks: weeks}} = Queries.weekly_series(admin, "A", 4, nil, @m)

      assert [%{asistencia: nil, recorded: false}, %{asistencia: 30.0, recorded: true} | _] =
               weeks
    end

    test "an explicit zero is recorded evidence; an absent category is nil, never 0", %{
      org: org,
      admin: admin
    } do
      rec!(org, 1, 101, thu(0), 30)
      rec!(org, 2, 101, thu(0), 20)
      rec!(org, 2, 103, thu(0), 0)

      {:ok, net} = Queries.network_status(admin, @m, "Guests")
      assert net.category_total.total == 0
      assert net.category_total.coverage == %{recorded: 1, active: 4}
      by_name = Map.new(net.campuses, &{&1.name, &1.category_value})
      assert by_name["A"] == nil
      assert by_name["B"] == 0

      # Nobody recorded Guests this week: the aggregate is nil, not 0.
      {:ok, net} = Queries.network_status(admin, Date.add(@m, -7), "Guests")
      assert net.category_total.total == nil
      assert net.category_total.coverage.recorded == 0

      # The internal accessor keeps its 0 default for callers that need a number.
      assert Metrics.value(%{asistencia: 1, parts: %{}}, 999) == 0
      assert Metrics.recorded(%{asistencia: 1, captured: true, parts: %{}}, 999) == nil
    end

    test "money is kept and queryable but never adds to attendance", %{org: org, admin: admin} do
      rec!(org, 1, 101, thu(0), 30)
      rec!(org, 1, 200, thu(0), 900)

      {:ok, net} = Queries.network_status(admin, @m, "Offerings")
      assert net.category_total.total == 900
      assert net.totals.asistencia == 30

      {:ok, %{weeks: [w | _]}} = Queries.weekly_series(admin, "A", 4, "Offerings", @m)
      # The series field is named `asistencia` even for money.
      assert w.asistencia == 900
    end

    test "a campus with only money is not captured and counts as missing", %{
      org: org,
      admin: admin
    } do
      rec!(org, 1, 200, thu(0), 900)

      {:ok, net} = Queries.network_status(admin, @m)
      assert net.sin_datos
      assert {:ok, %{campuses: missing}} = Queries.missing_reports(admin, @m)
      assert "A" in missing
    end

    test "an explicit attendance zero is a captured week", %{org: org, admin: admin} do
      rec!(org, 1, 101, thu(0), 0)

      {:ok, net} = Queries.network_status(admin, @m)
      assert net.captured == ["A"]
      assert net.totals.asistencia == 0
    end
  end

  describe "missing weeks and comparisons" do
    test "weekly_series returns calendar weeks: a gap is nil, a recorded zero is 0", %{
      org: org,
      admin: admin
    } do
      rec!(org, 1, 101, thu(0), 30)
      rec!(org, 1, 101, thu(1), 0)
      rec!(org, 1, 101, thu(3), 28)

      {:ok, %{weeks: weeks}} = Queries.weekly_series(admin, "A", 5, nil, @m)
      assert Enum.map(weeks, & &1.monday) == for(i <- 0..4, do: Date.add(@m, -7 * i))
      assert Enum.map(weeks, & &1.asistencia) == [30, 0, nil, 28, nil]
      assert Enum.map(weeks, & &1.recorded) == [true, true, false, true, false]
    end

    test "network recorded totals stay as recorded and the comparison is like for like",
         %{org: org, admin: admin} do
      rec!(org, 1, 101, thu(0), 15)
      rec!(org, 1, 101, thu(1), 12)
      rec!(org, 2, 101, thu(1), 8)

      {:ok, net} = Queries.network_status(admin, @m)
      assert net.totals.asistencia == 15
      assert net.previous_total == 20
      assert net.comparison == %{campuses: 1, current: 15, previous: 12, diff: 3, pct: 25.0}

      {:ok, %{campuses: missing}} = Queries.missing_reports(admin, @m)
      %{headline: h} = Overview.build(net, missing)
      assert %{compared: 1, reported: 1} = h
      assert h.delta == 3
      assert_in_delta h.delta_pct, 25.0, 0.01
    end

    test "a campus whose last record is old keeps its history but is not recorded this week", %{
      org: org,
      admin: admin
    } do
      # Eight declining weeks that ended three weeks before @m.
      for {v, i} <- Enum.with_index([30, 40, 50, 60, 70, 80, 90, 100]),
          do: rec!(org, 3, 101, thu(3 + i), v)

      rec!(org, 1, 101, thu(0), 30)

      {:ok, net} = Queries.network_status(admin, @m)
      c = Enum.find(net.campuses, &(&1.name == "C"))
      assert c.monday == Date.add(@m, -21)
      assert c.health == :deteriorating
      assert %{recorded_this_week: false, weeks_since_record: 3, current: nil, change: nil} = c
      assert c.last_recorded_attendance == 30
      refute "C" in net.captured

      {:ok, %{campuses: declining}} = Queries.declining_campuses(admin, @m)
      assert "C" in Enum.map(declining, & &1.name)
    end
  end

  describe "time zones" do
    test "Metrics.weekly buckets Sunday 20:00 local (Monday 01:00 UTC) into the week that ends",
         %{org: org} do
      at = DateTime.new!(~D[2026-11-23], ~T[01:00:00])
      r = rec!(org, 4, 101, at, 25)

      assert %{4 => [%{monday: @m}]} =
               Metrics.weekly([r], [%{cm_id: 101, metric: :suma}], org.timezone)
    end

    test "assistant queries bound the window at local midnight, keeping that record",
         %{org: org, admin: admin} do
      # Sunday 20:00 in Cancun = Monday 01:00 UTC: inside its local week.
      rec!(org, 4, 101, DateTime.new!(~D[2026-11-23], ~T[01:00:00]), 25)

      {:ok, net} = Queries.network_status(admin, @m)
      refute net.sin_datos
      assert net.captured == ["D"]
    end
  end
end
