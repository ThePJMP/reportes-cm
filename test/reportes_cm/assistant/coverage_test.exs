defmodule ReportesCm.Assistant.CoverageTest do
  @moduledoc "Phase 1B: absence, coverage, like-for-like comparison and stale campuses, per actor."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Accounts
  alias ReportesCm.Assistant.Queries
  alias ReportesCm.Reports.CmRecord

  @m ~D[2026-11-16]

  defp rec!(org, campus, cat, weeks_ago, value) do
    CmRecord
    |> Ash.Changeset.for_create(:upsert, %{
      organization_id: org.id,
      cm_id: System.unique_integer([:positive]),
      campus_cm_id: campus,
      category_cm_id: cat,
      service_at: DateTime.new!(Date.add(@m, -7 * weeks_ago + 3), ~T[15:00:00]),
      value: value
    })
    |> Ash.create!(authorize?: false)
  end

  setup do
    org = organization!()
    category!(org, %{cm_id: 101, name: "Attendance", metric: :suma})
    category!(org, %{cm_id: 103, name: "Guests", metric: :none})
    category!(org, %{cm_id: 200, name: "Offerings", format: "currency", kind: "Money"})

    for {id, name} <- [{1, "A"}, {2, "B"}, {3, "C"}], do: campus!(org, %{cm_id: id, name: name})
    [a, b, _c] = Enum.map(1..3, &campus_id(org, &1))

    %{
      org: org,
      admin: Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1"),
      pastor_a: Accounts.ensure_pastor!("a@iglesia.mx", "supersecreta1", [a]),
      pastor_b: Accounts.ensure_pastor!("b@iglesia.mx", "supersecreta1", [b])
    }
  end

  defp campus_id(org, cm_id) do
    ReportesCm.Setup.Campus
    |> Ash.read!(authorize?: false)
    |> Enum.find(&(&1.organization_id == org.id and &1.cm_id == cm_id))
    |> Map.fetch!(:id)
  end

  describe "category coverage is independent of attendance" do
    setup %{org: org} do
      # A: attendance, no offerings. B: offerings, no attendance. C: guests 0 and no attendance.
      rec!(org, 1, 101, 0, 30)
      rec!(org, 2, 200, 0, 900)
      rec!(org, 3, 103, 0, 0)
      :ok
    end

    test "each metric reports its own coverage and a distinguishable value per campus", %{
      admin: admin
    } do
      {:ok, att} = Queries.network_status(admin, @m)
      assert att.coverage == %{recorded: 1, active: 3}
      assert att.captured == ["A"]
      assert att.totals.asistencia == 30

      {:ok, money} = Queries.network_status(admin, @m, "Offerings")
      assert money.category_total.total == 900
      assert money.category_total.coverage == %{recorded: 1, active: 3}

      assert Map.new(money.campuses, &{&1.name, &1.category_value}) ==
               %{"A" => nil, "B" => 900, "C" => nil}

      {:ok, guests} = Queries.network_status(admin, @m, "Guests")
      # Recorded zero is evidence: the total is 0 with one campus recording, not nil.
      assert guests.category_total.total == 0
      assert guests.category_total.coverage == %{recorded: 1, active: 3}
      # C has Guests (an explicit 0) but no attendance: it is listed with no attendance state.
      by_name = Map.new(guests.campuses, &{&1.name, &1})
      assert %{"A" => %{category_value: nil}, "B" => %{category_value: nil}} = by_name
      assert %{category_value: 0.0, health: :no_data} = by_name["C"]
    end

    test "a series follows the presence of its own category", %{admin: admin} do
      {:ok, %{weeks: [now | _]}} = Queries.weekly_series(admin, "B", 2, "Offerings", @m)
      assert %{asistencia: 900.0, recorded: true} = now
      {:ok, %{weeks: [now | _]}} = Queries.weekly_series(admin, "B", 2, nil, @m)
      assert %{asistencia: nil, recorded: false} = now
      {:ok, %{weeks: [now | _]}} = Queries.weekly_series(admin, "C", 2, "Guests", @m)
      assert %{asistencia: 0.0, recorded: true} = now
    end
  end

  describe "like-for-like comparison per actor" do
    setup %{org: org} do
      rec!(org, 1, 101, 0, 15)
      rec!(org, 1, 101, 1, 12)
      rec!(org, 2, 101, 1, 8)
      :ok
    end

    test "admin: recorded totals 20 -> 15, comparable 12 -> 15 over one campus", %{admin: admin} do
      {:ok, net} = Queries.network_status(admin, @m)
      assert net.previous_total == 20
      assert net.totals.asistencia == 15
      assert net.comparison == %{campuses: 1, current: 15, previous: 12, diff: 3, pct: 25.0}
      assert net.coverage == %{recorded: 1, active: 3}
    end

    test "viewer of A sees only its own cohort", %{pastor_a: pastor} do
      {:ok, net} = Queries.network_status(pastor, @m)
      assert net.previous_total == 12
      assert net.comparison.campuses == 1
      assert net.coverage == %{recorded: 1, active: 1}
    end

    test "viewer of B has a previous record but no current one: no totals, no comparison", %{
      pastor_b: pastor
    } do
      {:ok, net} = Queries.network_status(pastor, @m)
      assert net.sin_datos
      assert net.totals.asistencia == nil
      assert net.previous_total == 8
      assert net.comparison == nil
      assert net.coverage == %{recorded: 0, active: 1}
    end
  end

  describe "empty and money-only datasets" do
    test "nothing recorded: totals and series are nil, never 0", %{admin: admin} do
      {:ok, net} = Queries.network_status(admin, @m, "Guests")
      assert net.totals.asistencia == nil
      assert net.previous_total == nil
      assert net.comparison == nil
      assert %{total: nil, previous_total: nil, comparison: nil} = net.category_total

      {:ok, %{weeks: weeks}} = Queries.weekly_series(admin, "A", 3, nil, @m)
      assert Enum.all?(weeks, &(&1.asistencia == nil and &1.recorded == false))
    end

    test "a money-only week is not an attendance record", %{org: org, admin: admin} do
      rec!(org, 1, 200, 0, 500)

      {:ok, net} = Queries.network_status(admin, @m)
      assert net.sin_datos
      assert net.totals.asistencia == nil

      {:ok, %{weeks: [w | _]}} = Queries.weekly_series(admin, "A", 2, nil, @m)
      assert %{asistencia: nil, recorded: false} = w
    end
  end

  describe "stale campuses" do
    setup %{org: org} do
      for {v, i} <- Enum.with_index([30, 40, 50, 60, 70, 80, 90, 100]),
          do: rec!(org, 3, 101, 3 + i, v)

      rec!(org, 1, 101, 0, 30)
      :ok
    end

    test "campus_health separates the requested week from the last recorded one", %{
      admin: admin
    } do
      {:ok, c} = Queries.campus_health(admin, "C", @m)
      assert c.monday == Date.add(@m, -21)
      assert %{recorded_this_week: false, weeks_since_record: 3, current: nil} = c
      assert c.last_recorded_attendance == 30.0
      assert c.health == :deteriorating

      {:ok, a} = Queries.campus_health(admin, "A", @m)
      assert %{recorded_this_week: true, weeks_since_record: 0, current: 30.0} = a
    end

    test "coverage counts only campuses that recorded the requested week", %{admin: admin} do
      {:ok, net} = Queries.network_status(admin, @m)
      assert net.coverage == %{recorded: 1, active: 3}
      assert net.captured == ["A"]
    end
  end
end
