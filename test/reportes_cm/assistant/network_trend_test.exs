defmodule ReportesCm.Assistant.NetworkTrendTest do
  @moduledoc "Phase 3B: `network_trend` cohort semantics, trend, categories, scope and schema."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.{Accounts, Assistant, Metrics}
  alias ReportesCm.Assistant.Queries
  alias ReportesCm.Reports.CmRecord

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

  # `values`: newest first, index = weeks before `newest`; `nil` = no record that week.
  defp series!(org, campus, values, opts) do
    newest = opts[:newest] || @m
    cat = opts[:category] || 101

    for {v, i} <- Enum.with_index(values), v != nil do
      CmRecord
      |> Ash.Changeset.for_create(:upsert, %{
        organization_id: org.id,
        cm_id: System.unique_integer([:positive]),
        campus_cm_id: campus,
        category_cm_id: cat,
        service_at: DateTime.new!(Date.add(newest, -7 * i + 3), ~T[15:00:00]),
        value: v
      })
      |> Ash.create!(authorize?: false)
    end
  end

  defp add!(org, id, name, values, opts \\ []) do
    campus!(org, %{cm_id: id, name: name})
    series!(org, id, values, opts)
  end

  defp trend(args \\ %{}, actor \\ admin()) do
    {:ok, t} =
      Queries.network_trend(actor, args[:week] || @m, args[:weeks] || 12, args[:category])

    t
  end

  defp week(t, monday), do: Enum.find(t.weeks, &(&1.monday == monday))

  test "an organization that does not exist yet has no cohort and no trend" do
    t = trend(%{weeks: 12})
    assert length(t.weeks) == 12
    assert t.cohort.size == 0 and t.active_campuses == 0
    assert Enum.all?(t.weeks, &(&1.recorded_total == nil and &1.comparable_total == nil))
    assert t.trend == nil and t.change == nil
    assert t.trend_note =~ "no comparison cohort"
  end

  test "a single campus: its own recorded weeks are the cohort" do
    org = org!()
    add!(org, 1, "A", [24, 22, 20, 18, 16, 14, 12, 10])
    t = trend()
    assert %{size: 1, comparable_weeks: 8} = t.cohort
    assert t.trend.label == :up and t.trend.weeks == 8
    assert t.trend.from == Date.add(@m, -49) and t.trend.to == @m
    assert t.change.from_total == 10 and t.change.to_total == 24 and t.change.diff == 14
    assert t.trend_note == nil
  end

  test "newest first, one entry per calendar week including weeks without any record" do
    org = org!()
    add!(org, 1, "A", [10, nil, nil, 10])
    t = trend(%{weeks: 5})
    assert t.order == "newest_first"
    assert Enum.map(t.weeks, & &1.monday) == for(i <- 0..4, do: Date.add(@m, -7 * i))
    assert t.period == %{from: Date.add(@m, -28), to: @m, weeks: 5, anchor_in_progress: false}
    refute Map.has_key?(t.cohort, :note)
    gap = week(t, Date.add(@m, -7))

    assert gap.recorded_total == nil and gap.recorded_campuses == 0 and
             gap.comparable_total == nil
  end

  test "recorded totals and the fixed cohort are different figures (A 10->12, B 20->absent)" do
    org = org!()
    add!(org, 1, "A", [12, 10])
    add!(org, 2, "B", [nil, 20])
    t = trend(%{weeks: 2})

    [now, before] = t.weeks
    assert {now.recorded_total, before.recorded_total} == {12, 30}
    assert {now.comparable_total, before.comparable_total} == {12, 10}
    assert t.cohort.size == 1 and t.active_campuses == 2
    assert t.change.pct == 20.0
  end

  test "a cohort member without a historical record: that week is null, never 0 nor a smaller cohort" do
    org = org!()
    add!(org, 1, "A", List.duplicate(10, 8))
    add!(org, 2, "B", [10, 10, 10, nil, 10, 10, 10, 10])
    t = trend()
    hole = week(t, Date.add(@m, -21))
    assert hole.comparable_total == nil
    assert hole.cohort_recorded == 1 and hole.recorded_total == 10
    assert week(t, Date.add(@m, -14)).comparable_total == 20
    assert t.cohort.comparable_weeks == 7
    assert t.trend.weeks == 7
  end

  test "changing participation: a campus that joined late makes earlier weeks non-comparable" do
    org = org!()
    add!(org, 1, "Old", List.duplicate(10, 8))
    add!(org, 2, "Joined", [10, 10])
    t = trend()
    assert week(t, @m).comparable_total == 20
    assert week(t, Date.add(@m, -14)).comparable_total == nil
    assert week(t, Date.add(@m, -14)).recorded_total == 10
    assert t.cohort.comparable_weeks == 2
    assert t.trend == nil and t.trend_note =~ "Insufficient comparable observations"
  end

  test "an explicit zero is a comparable value; an absent record is not" do
    org = org!()
    add!(org, 1, "A", [0, 5, nil, 5])
    t = trend(%{weeks: 4})
    assert week(t, @m).recorded_total == 0 and week(t, @m).comparable_total == 0
    assert week(t, Date.add(@m, -14)).recorded_total == nil
    assert week(t, Date.add(@m, -14)).comparable_total == nil
    assert t.change.pct == -100.0
  end

  test "no campus recorded the anchor week: no cohort, no comparison" do
    org = org!()
    add!(org, 1, "A", [nil, 10, 10, 10, 10, 10, 10])
    t = trend()
    assert t.cohort.size == 0
    assert Enum.all?(t.weeks, &(&1.comparable_total == nil))
    assert t.change == nil and t.trend == nil
    assert t.trend_note =~ "no comparison cohort"
    assert week(t, Date.add(@m, -7)).recorded_total == 10
  end

  describe "trend direction (Metrics.trend, the classification's own regression)" do
    test "down" do
      org = org!()
      add!(org, 1, "A", [10, 12, 14, 16, 18, 20, 22, 24])
      assert %{label: :down, pct: pct} = trend().trend
      assert pct < -10
    end

    test "flat" do
      org = org!()
      add!(org, 1, "A", List.duplicate(10, 8))
      assert %{label: :flat} = trend().trend
    end

    test "insufficient history is not forced into a label" do
      org = org!()
      add!(org, 1, "A", [10, 11, 12, 13, 14])
      t = trend()
      assert t.trend == nil and t.trend_note =~ "Insufficient comparable observations"
      assert t.change.diff == -4
    end

    test "the same points give the same trend as the campus classification" do
      org = org!()
      values = [24, 22, 20, 18, 16, 14, 12, 10]
      add!(org, 1, "A", values)

      weeks =
        for {v, i} <- Enum.with_index(values), do: %{monday: Date.add(@m, -7 * i), asistencia: v}

      assert trend().trend == Metrics.trend(weeks)
    end
  end

  describe "reporting weeks" do
    test "an earlier anchor ignores later records and its cohort is its own" do
      org = org!()
      add!(org, 1, "A", List.duplicate(10, 8))
      before = trend()
      series!(org, 1, [0], newest: Date.add(@m, 7))
      assert trend() == before
      later = trend(%{week: Date.add(@m, 7)})
      assert hd(later.weeks).recorded_total == 0
    end

    test "any date of the anchor week selects its Monday" do
      org = org!()
      add!(org, 1, "A", List.duplicate(10, 8))
      assert trend(%{week: ~D[2026-11-19]}) == trend()
    end

    test "the current week is flagged and kept out of change and trend" do
      org = org!()
      current = Metrics.monday_of(Date.utc_today())
      add!(org, 1, "A", [3, 20, 20, 20, 20, 20, 20, 20], newest: current)
      t = trend(%{week: current})
      assert t.period.anchor_in_progress
      assert hd(t.weeks).in_progress == true
      assert t.cohort.note =~ "may not represent the network"
      assert hd(t.weeks).comparable_total == 3
      assert t.change.to == Date.add(current, -7)
      assert t.trend.to == Date.add(current, -7)
      assert t.trend.label == :flat
      refute Enum.any?(tl(t.weeks), &Map.has_key?(&1, :in_progress))
    end

    test "a future week is rejected as invalid, not shown as missing" do
      org!()
      future = Date.add(Date.utc_today(), 21)

      assert {:error, %Ash.Error.Action.InvalidArgument{field: :week, message: msg}} =
               Queries.network_trend(admin(), future, 12, nil)

      assert msg =~ "future"
    end

    test "a Sunday-night record in the organization's timezone stays in its local week" do
      org = org!()
      campus!(org, %{cm_id: 1, name: "A"})
      # Sunday 23:30 in Cancun (UTC-5) is already Monday in UTC.
      local = DateTime.new!(Date.add(@m, 6), ~T[23:30:00], "America/Cancun")
      assert DateTime.to_date(DateTime.shift_zone!(local, "Etc/UTC")) == Date.add(@m, 7)

      CmRecord
      |> Ash.Changeset.for_create(:upsert, %{
        organization_id: org.id,
        cm_id: 1,
        campus_cm_id: 1,
        category_cm_id: 101,
        service_at: DateTime.shift_zone!(local, "Etc/UTC"),
        value: 9
      })
      |> Ash.create!(authorize?: false)

      t = trend(%{weeks: 2})
      assert week(t, @m).recorded_total == 9
      assert week(t, Date.add(@m, -7)).recorded_total == nil
    end
  end

  describe "categories" do
    setup do
      org = org!()

      category!(org, %{
        cm_id: 200,
        name: "Offerings",
        format: "currency",
        kind: "Money",
        synonyms: ["Giving"]
      })

      category!(org, %{cm_id: 300, name: "Salvations", metric: :none, synonyms: ["Decisions"]})
      category!(org, %{cm_id: 301, name: "Online", parent_cm_id: 300, metric: :none})
      category!(org, %{cm_id: 302, name: "Retreat", active: false, metric: :none})
      %{org: org}
    end

    test "a currency category is trended with its unit and its own coverage", %{org: org} do
      add!(org, 1, "A", List.duplicate(10, 8))
      add!(org, 2, "B", List.duplicate(10, 8))
      series!(org, 1, [500, 400, 300, 200, 100, 100, 100], category: 200)
      series!(org, 2, [500, nil, 300], category: 200)

      t = trend(%{category: "giving"})
      assert %{name: "Offerings", unit: "currency", attendance: "none"} = t.category
      assert t.category.currency == ReportesCm.Setup.currency()
      assert t.cohort.size == 2
      assert week(t, @m).comparable_total == 1000
      # attendance covers both campuses every week; the category does not
      assert week(t, Date.add(@m, -7)).comparable_total == nil
      assert week(t, Date.add(@m, -7)).recorded_total == 400
      assert week(t, Date.add(@m, -21)).recorded_campuses == 1
    end

    test "attendance is the default and echoes it", %{org: org} do
      add!(org, 1, "A", [10])
      assert %{name: "Attendance", unit: "count"} = trend().category
    end

    test "an inactive category keeps its historical records", %{org: org} do
      add!(org, 1, "A", [nil, nil])
      series!(org, 1, [7, 5], category: 302)
      t = trend(%{category: "Retreat", weeks: 2})
      assert t.category.active == false
      assert week(t, @m).recorded_total == 7
    end

    test "a parent category is never the sum of its children", %{org: org} do
      add!(org, 1, "A", [nil])
      series!(org, 1, [4], category: 301)
      t = trend(%{category: "Salvations", weeks: 1})
      assert hd(t.weeks).recorded_total == nil
      assert t.category.children == ["Online"]
      assert Enum.any?(t.category.notes, &(&1 =~ "never summed"))
      assert hd(trend(%{category: "Online", weeks: 1}).weeks).recorded_total == 4
    end

    test "an unknown category is a useful error", %{org: org} do
      add!(org, 1, "A", [10])

      assert {:error, %Ash.Error.Action.InvalidArgument{field: :category, message: msg}} =
               Queries.network_trend(admin(), @m, 12, "Nope")

      assert msg =~ "Category not found. Available:"
    end
  end

  describe "scope" do
    test "a viewer's cohort, coverage and totals only count assigned campuses" do
      org = org!()
      add!(org, 1, "Mine", List.duplicate(10, 8))
      add!(org, 2, "Other", List.duplicate(50, 8))

      mine =
        ReportesCm.Setup.Campus |> Ash.read!(authorize?: false) |> Enum.find(&(&1.name == "Mine"))

      pastor =
        Accounts.ensure_pastor!(
          "p#{System.unique_integer([:positive])}@iglesia.mx",
          "supersecreta1",
          [mine.id]
        )

      t = trend(%{weeks: 8}, pastor)
      assert t.active_campuses == 1 and t.cohort.size == 1
      assert Enum.all?(t.weeks, &(&1.recorded_total == 10))
      refute Jason.encode!(t) =~ "Other"
      assert trend().cohort.size == 2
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
      assert hd(trend(%{weeks: 1}).weeks).recorded_total == 12
    end
  end

  describe "the dashboard line keeps its shape" do
    test "Queries.network_trend/1 still returns campuses and weeks with total and covered" do
      org = org!()
      add!(org, 1, "A", [10, 10, nil, 10])
      add!(org, 2, "B", [10])
      t = Queries.network_trend(admin())
      assert t.campuses == 2 and length(t.weeks) == 12
      last = List.last(t.weeks)
      assert last.total == 20 and last.covered == 2
      assert %{covered: 1} = Enum.at(t.weeks, -2)
      assert Enum.at(t.weeks, -2).total == 10
    end
  end

  describe "serialized AshAi tool" do
    setup do
      %{
        tool: hd(AshAi.Tools.list(otp_app: :reportes_cm, tools: [:network_trend])),
        registry:
          elem(
            AshAi.Tools.build_tools_and_registry(otp_app: :reportes_cm, tools: [:network_trend]),
            1
          )
      }
    end

    test "schema: optional week/weeks/category, weeks bounded 1..26", %{tool: tool} do
      props = tool.parameter_schema["properties"]["input"]["properties"]
      assert props |> Map.keys() |> Enum.sort() == ["category", "week", "weeks"]
      assert %{"format" => "date"} = props["week"]
      assert %{"minimum" => 1, "maximum" => 26} = props["weeks"]
      assert tool.description =~ "comparable_total"
      assert tool.description =~ "not pastoral or spiritual health"
    end

    test "registry: optional arguments, default 12 weeks, useful errors", %{registry: r} do
      org = org!()
      add!(org, 1, "A", List.duplicate(10, 8))
      ctx = %{actor: admin()}

      assert {:ok, json, _} = r["network_trend"].(%{"input" => %{"week" => "2026-11-16"}}, ctx)
      assert length(Jason.decode!(json)["weeks"]) == 12
      assert {:ok, _, _} = r["network_trend"].(%{}, ctx)

      assert {:ok, _, _} =
               r["network_trend"].(
                 %{"input" => %{"week" => nil, "weeks" => nil, "category" => nil}},
                 ctx
               )

      assert {:ok, j, _} = r["network_trend"].(%{"input" => %{"weeks" => 26}}, ctx)
      assert length(Jason.decode!(j)["weeks"]) == 26
      assert {:error, m} = r["network_trend"].(%{"input" => %{"weeks" => 27}}, ctx)
      assert m =~ "weeks"
      assert {:error, m} = r["network_trend"].(%{"input" => %{"weeks" => 0}}, ctx)
      assert m =~ "weeks"
      assert {:error, m} = r["network_trend"].(%{"input" => %{"week" => "nope"}}, ctx)
      assert m =~ "week"

      future = Date.utc_today() |> Date.add(30) |> Date.to_iso8601()
      assert {:error, m} = r["network_trend"].(%{"input" => %{"week" => future}}, ctx)
      assert m =~ "future"
      assert {:error, m} = r["network_trend"].(%{}, %{})
      assert m =~ "authenticated user"
    end

    test "the code interface works", %{} do
      org = org!()
      add!(org, 1, "A", [10])

      assert {:ok, %{period: %{weeks: 3}}} =
               Assistant.network_trend(%{week: @m, weeks: 3}, actor: admin())
    end
  end

  test "payload for 40 campuses stays bounded and does not grow per campus" do
    org = org!()
    for id <- 1..40, do: add!(org, id, "Campus #{id}", Enum.map(0..25, &(10 + id + rem(&1, 3))))

    sizes =
      for n <- [12, 26] do
        {:ok, t} = Queries.network_trend(admin(), @m, n, nil)
        assert t.cohort.size == 40
        {n, t |> Jason.encode!() |> byte_size()}
      end

    {:ok, status} = Queries.network_status(admin(), @m, nil)
    status_bytes = status |> Jason.encode!() |> byte_size()
    assert Enum.all?(sizes, fn {_, b} -> b < status_bytes end)
    assert elem(Enum.at(sizes, 0), 1) < elem(Enum.at(sizes, 1), 1)
    send(self(), {:sizes, sizes})
    assert_received {:sizes, _}
  end

  describe "trend_note distinguishes why a trend is null" do
    test "enough comparable weeks over the request but too few inside the 12-week regression window" do
      org = org!()
      add!(org, 1, "A", [10, 11, 12] ++ List.duplicate(nil, 12) ++ [9, 9, 9, 9])
      t = trend(%{weeks: 26})

      assert t.cohort.comparable_weeks == 7
      assert t.trend == nil
      assert t.trend_note =~ "regression window"
      assert t.trend_note =~ "3 of 7"
      refute t.trend_note =~ "zero"
      assert t.change.from == Date.add(@m, -18 * 7)
    end

    test "too few comparable observations overall" do
      org = org!()
      add!(org, 1, "A", [10, 11, 12])
      t = trend(%{weeks: 26})
      assert t.trend == nil and t.trend_note =~ "Insufficient comparable observations"
    end

    test "a zero baseline is its own case" do
      org = org!()
      add!(org, 1, "A", List.duplicate(0, 8))
      t = trend()
      assert t.cohort.comparable_weeks == 8
      assert t.trend == nil
      assert t.trend_note =~ "zero or unusable"
    end

    test "no cohort is its own case" do
      org = org!()
      add!(org, 1, "A", List.duplicate(nil, 3) ++ [5, 5, 5, 5, 5, 5, 5])
      assert trend(%{weeks: 26}).trend_note =~ "no comparison cohort"
    end
  end

  test "trend range and sample size describe the observations actually used, not the request" do
    org = org!()
    add!(org, 1, "A", Enum.map(0..24, &(100 - &1)))
    t = trend(%{weeks: 26})

    assert t.cohort.comparable_weeks == 25
    assert t.trend.weeks == 12
    assert t.trend.to == @m
    assert t.trend.from == Date.add(@m, -11 * 7)
    # `change` spans the whole comparable history; `trend` only the regression window.
    assert t.change.from == Date.add(@m, -24 * 7)
    assert t.trend == Metrics.trend(Enum.take(trend_points(t), 25))
  end

  defp trend_points(t) do
    for w <- t.weeks,
        w.comparable_total != nil,
        do: %{monday: w.monday, asistencia: w.comparable_total}
  end
end
