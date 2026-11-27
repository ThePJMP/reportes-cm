defmodule ReportesCm.Assistant.NetworkOverviewTest do
  @moduledoc "Phase 3A: `network_overview` contract, bounds, history, scope and schema."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.{Accounts, Assistant}
  alias ReportesCm.Assistant.Queries
  alias ReportesCm.Reports.CmRecord

  # Last complete week relative to the fixed "today" the suite does not control: far enough in
  # the past to always be complete, with `@m + 7` still a past week.
  @m ~D[2026-11-16]

  # Unique emails: async tests inserting the same user row can deadlock on its unique index.
  defp admin do
    Process.get(:admin) ||
      Accounts.ensure_admin!(
        "admin#{System.unique_integer([:positive])}@iglesia.mx",
        "supersecreta1"
      )
      |> tap(&Process.put(:admin, &1))
  end

  defp org!, do: organization!() |> tap(&category!(&1, %{cm_id: 101, name: "Att", metric: :suma}))

  defp campus_ids(org),
    do:
      ReportesCm.Setup.Campus
      |> Ash.read!(authorize?: false)
      |> Enum.filter(&(&1.organization_id == org.id))

  # `values`: attendance newest first, index = weeks before `@m`; `nil` = no record that week.
  defp series!(org, campus, values, newest \\ @m) do
    for {v, i} <- Enum.with_index(values), v != nil do
      CmRecord
      |> Ash.Changeset.for_create(:upsert, %{
        organization_id: org.id,
        cm_id: System.unique_integer([:positive]),
        campus_cm_id: campus,
        category_cm_id: 101,
        service_at: DateTime.new!(Date.add(newest, -7 * i + 3), ~T[15:00:00]),
        value: v
      })
      |> Ash.create!(authorize?: false)
    end
  end

  defp add!(org, id, name, values) do
    campus!(org, %{cm_id: id, name: name})
    series!(org, id, values)
  end

  defp overview(actor \\ admin(), week \\ @m) do
    {:ok, o} = Queries.network_overview(actor, week)
    o
  end

  defp names(group), do: Enum.map(group.campuses, & &1.name)

  # A network with every situation the overview distinguishes (7 campuses).
  defp seven!(org) do
    add!(org, 1, "Up", [30, 20, 20, 20, 20, 20, 20])
    add!(org, 2, "Down", [18, 20, 22, 24, 26, 28, 30])
    add!(org, 3, "New", [12])
    add!(org, 4, "Zero", [0, 10, 10, 10, 10, 10, 10])
    add!(org, 5, "Stable", [10, 10, 10, 10, 10, 10, 10])
    add!(org, 6, "Gone", [nil, nil, nil, 15, 15, 15, 15, 15])
    campus!(org, %{cm_id: 7, name: "Never"})
  end

  test "an organization that does not exist yet answers with empty groups" do
    o = overview()
    assert o.data_availability.coverage == %{recorded: 0, active: 0}
    assert o.attendance.recorded_total == nil
    assert o.attendance.comparison == nil
    assert %{total: 0, shown: 0, campuses: []} = o.attendance.favorable
    assert %{total: 0} = o.data_availability.no_record
  end

  test "a campus without records is no_record, never a zero" do
    org = org!()
    campus!(org, %{cm_id: 1, name: "A"})
    o = overview()
    assert o.attendance.recorded_total == nil
    assert o.data_availability.coverage == %{recorded: 0, active: 1}

    assert [
             %{
               name: "A",
               health: :no_data,
               reason: :no_attendance_record,
               last_recorded_week: nil
             }
           ] =
             o.data_availability.no_record.campuses
  end

  test "one new campus: recorded, insufficient history, nothing to compare" do
    org = org!()
    add!(org, 1, "A", [12])
    o = overview()
    assert o.attendance.recorded_total == 12
    assert o.attendance.comparison == nil
    assert ["A"] == names(o.data_availability.limited_history)
    assert o.attendance.favorable.total == 0 and o.attendance.attention.total == 0
  end

  test "an explicit zero is a recorded total, not missing" do
    org = org!()
    add!(org, 1, "A", [0])
    o = overview()
    assert o.attendance.recorded_total == 0
    assert o.data_availability.coverage == %{recorded: 1, active: 1}
    assert o.data_availability.no_record.total == 0
  end

  test "seven campuses: each situation lands in its own group with its evidence" do
    org = org!()
    seven!(org)
    o = overview()

    assert o.period == %{monday: @m, sunday: ~D[2026-11-22], complete: true}
    assert o.data_availability.coverage == %{recorded: 5, active: 7}
    assert o.attendance.recorded_total == 70

    # like for like: only the 4 campuses that recorded both weeks (New has no previous week)
    cmp = o.attendance.comparison
    assert {cmp.campuses, cmp.current, cmp.previous, cmp.diff} == {4, 58, 60, -2}

    assert ["Up"] == names(o.attendance.favorable)

    assert [%{health: :strong, reason: :up_trend_at_or_above_reference} = up] =
             o.attendance.favorable.campuses

    assert up.change.diff == 10

    assert "Down" in names(o.attendance.attention)
    down = Enum.find(o.attendance.attention.campuses, &(&1.name == "Down"))
    assert %{health: :deteriorating, reason: :down_trend_below_reference} = down
    assert down.current == 18
    assert is_float(down.avg_diff_pct)

    assert ["New"] == names(o.data_availability.limited_history)

    # historical state, but no record this week: kept apart, with last recorded period
    [gone, never] = o.data_availability.no_record.campuses
    assert %{name: "Gone", weeks_since_record: 3} = gone
    assert gone.last_recorded_attendance == 15
    assert gone.last_recorded_week == Date.add(@m, -21)
    assert %{name: "Never", health: :no_data, last_recorded_week: nil} = never
    refute Map.has_key?(gone, :current)
  end

  test "no comparable cohort: campuses recorded this week but none the previous one" do
    org = org!()
    add!(org, 1, "A", [10])
    add!(org, 2, "B", [20, nil, 20, 20, 20, 20, 20])
    assert overview().attendance.comparison == nil
  end

  test "40 campuses: bounded findings keep their matching totals and say they are a subset" do
    org = org!()

    ups = for n <- 1..8, do: {"Up#{n}", [20 + 4 * n, 20, 20, 20, 20, 20, 20]}
    downs = for n <- 1..10, do: {"Down#{n}", [18 - n, 20, 22, 24, 26, 28, 30]}
    news = for n <- 1..5, do: {"New#{n}", [12]}
    gones = for n <- 1..12, do: {"Gone#{n}", [nil, nil, n, 15, 15, 15, 15, 15]}
    stable = for n <- 1..5, do: {"Stable#{n}", List.duplicate(10, 7)}

    for {{name, values}, id} <- Enum.with_index(ups ++ downs ++ news ++ gones ++ stable, 1),
        do: add!(org, id, name, values)

    o = overview()
    a = o.attendance
    d = o.data_availability

    assert %{total: 8, shown: 3} = a.favorable
    assert %{total: 10, shown: 5} = a.attention
    assert %{total: 5, shown: 5} = d.limited_history
    assert %{total: 12, shown: 10} = d.no_record
    assert d.coverage == %{recorded: 28, active: 40}

    # biggest gain in people first; most recently recorded no_record campuses first
    assert names(a.favorable) == ["Up8", "Up7", "Up6"]
    assert hd(d.no_record.campuses).weeks_since_record == 2

    # payload: far smaller than the detailed per-campus status
    {:ok, status} = Queries.network_status(admin(), @m, nil)
    overview_bytes = o |> Jason.encode!() |> byte_size()
    status_bytes = status |> Jason.encode!() |> byte_size()
    assert overview_bytes < status_bytes / 2
  end

  describe "reporting weeks" do
    test "later records never change an earlier week's overview" do
      org = org!()
      seven!(org)
      before = overview()

      # a collapse recorded AFTER the requested week must not leak into its classification
      later = Date.add(@m, 7)
      for id <- 1..5, do: series!(org, id, [0], later)
      assert overview() == before
      assert overview(admin(), later).attendance.recorded_total == 0
    end

    test "any date in the week selects its Monday" do
      org = org!()
      seven!(org)
      assert overview(admin(), ~D[2026-11-19]) == overview()
    end

    test "the current week is allowed and flagged as in progress" do
      org = org!()
      seven!(org)
      today = Date.utc_today()
      assert {:ok, %{period: %{complete: false}}} = Queries.network_overview(admin(), today)
    end

    test "a future week is a validation error, not missing data" do
      org = org!()
      seven!(org)
      future = Date.add(Date.utc_today(), 21)

      assert {:error, %Ash.Error.Action.InvalidArgument{field: :week, message: msg}} =
               Queries.network_overview(admin(), future)

      assert msg =~ "future"
    end

    test "the default week is the last complete one" do
      org = org!()
      seven!(org)
      {:ok, o} = Queries.network_overview(admin(), nil)
      assert o.period.complete
      assert o.period.monday == Queries.last_complete_week(org.timezone)
    end
  end

  describe "scope" do
    test "a viewer sees only assigned campuses: no totals, coverage or names of others" do
      org = org!()
      seven!(org)
      [up] = Enum.filter(campus_ids(org), &(&1.name == "Up"))

      pastor =
        Accounts.ensure_pastor!(
          "p#{System.unique_integer([:positive])}@iglesia.mx",
          "supersecreta1",
          [up.id]
        )

      o = overview(pastor)
      assert o.data_availability.coverage == %{recorded: 1, active: 1}
      assert o.attendance.recorded_total == 30
      assert o.attendance.comparison.campuses == 1
      json = Jason.encode!(o)
      for other <- ~w(Down New Zero Stable Gone Never), do: refute(json =~ other)
      assert json =~ "Up"
    end

    test "a viewer without campuses sees an empty network" do
      org = org!()
      seven!(org)

      nobody =
        Accounts.ensure_pastor!(
          "n#{System.unique_integer([:positive])}@iglesia.mx",
          "supersecreta1",
          []
        )

      o = overview(nobody)
      assert o.data_availability.coverage == %{recorded: 0, active: 0}
      assert o.attendance.recorded_total == nil
    end

    test "no actor means no data" do
      {_t, registry} =
        AshAi.Tools.build_tools_and_registry(otp_app: :reportes_cm, tools: [:network_overview])

      assert {:error, msg} = registry["network_overview"].(%{"input" => %{}}, %{})
      assert msg =~ "authenticated user"
    end
  end

  test "works for an organization without WhatsApp configured" do
    org =
      organization!(%{
        waha_url: nil,
        waha_api_key: nil,
        waha_session: nil,
        waha_webhook_secret: nil,
        report_chat_id: nil
      })

    category!(org, %{cm_id: 101, name: "Att", metric: :suma})
    add!(org, 1, "A", [12])
    assert overview().attendance.recorded_total == 12
  end

  describe "serialized AshAi tool" do
    test "schema: one optional date argument, a description that routes the model" do
      [tool] = AshAi.Tools.list(otp_app: :reportes_cm, tools: [:network_overview])
      props = tool.parameter_schema["properties"]["input"]["properties"]
      assert Map.keys(props) == ["week"]
      assert %{"format" => "date"} = props["week"]
      assert tool.description =~ "network_status"
      assert tool.description =~ "not pastoral or spiritual health"
    end

    test "registry callback: omitted and null week work, a future or malformed week is an error" do
      org = org!()
      seven!(org)
      ctx = %{actor: admin()}

      {_t, r} =
        AshAi.Tools.build_tools_and_registry(otp_app: :reportes_cm, tools: [:network_overview])

      assert {:ok, _, _} = r["network_overview"].(%{}, ctx)
      assert {:ok, _, _} = r["network_overview"].(%{"input" => %{}}, ctx)
      assert {:ok, _, _} = r["network_overview"].(%{"input" => %{"week" => nil}}, ctx)
      assert {:ok, json, _} = r["network_overview"].(%{"input" => %{"week" => "2026-11-16"}}, ctx)
      assert json =~ "data_availability"

      future = Date.utc_today() |> Date.add(30) |> Date.to_iso8601()
      assert {:error, msg} = r["network_overview"].(%{"input" => %{"week" => future}}, ctx)
      assert msg =~ "future"
      assert {:error, msg} = r["network_overview"].(%{"input" => %{"week" => "nope"}}, ctx)
      assert msg =~ "week"
    end

    test "the code interface works with the optional week" do
      org = org!()
      seven!(org)
      assert {:ok, %{period: %{monday: @m}}} = Assistant.network_overview(@m, actor: admin())
    end
  end
end
