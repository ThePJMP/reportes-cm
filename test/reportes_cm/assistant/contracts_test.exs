defmodule ReportesCm.Assistant.ContractsTest do
  @moduledoc "Phase 2: serialized tool schemas, category resolution, health reasons, scope."
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.{Accounts, Assistant, Metrics}
  alias ReportesCm.Assistant.Queries
  alias ReportesCm.Reports.CmRecord

  @m ~D[2026-11-16]
  @tools ~w(network_overview network_trend network_status campus_health weekly_series recent_reports declining_campuses missing_reports categories)a

  describe "serialized tool schemas (AshAi.Tools.list/1)" do
    setup do
      tools = AshAi.Tools.list(otp_app: :reportes_cm, tools: @tools)
      %{tools: Map.new(tools, &{&1.name, &1})}
    end

    defp props(tool), do: tool.parameter_schema["properties"]["input"]["properties"] || %{}

    test "all nine tools are registered", %{tools: tools} do
      assert tools |> Map.keys() |> Enum.sort() == @tools |> Enum.map(&to_string/1) |> Enum.sort()
    end

    test "week is a date argument on every week-scoped tool", %{tools: tools} do
      for t <- ~w(network_status campus_health weekly_series declining_campuses missing_reports) do
        assert %{"format" => "date"} = props(tools[t])["week"], t
      end
    end

    test "bounds are part of the schema", %{tools: tools} do
      assert %{"minimum" => 1, "maximum" => 26} = props(tools["weekly_series"])["weeks"]
      assert %{"minimum" => 1, "maximum" => 20} = props(tools["recent_reports"])["limit"]
      assert props(tools["categories"]) == %{}
    end

    test "descriptions state the semantics the model must not guess", %{tools: tools} do
      d = &tools[&1].description

      assert d.("network_status") =~ "like-for-like" or
               d.("network_status") =~ "NOT a like-for-like"

      assert d.("network_status") =~ "ATTENDANCE"
      assert d.("network_status") =~ "category_value"
      assert d.("weekly_series") =~ "newest_first"
      assert d.("weekly_series") =~ "real zero"
      assert d.("campus_health") =~ "not pastoral or spiritual health"
      assert d.("declining_campuses") =~ "historical classification"
      assert d.("missing_reports") =~ "cancelled"
      assert d.("recent_reports") =~ "1-20"
    end
  end

  describe "tool callbacks as the model calls them (AshAi registry)" do
    setup do
      org = organization!()
      category!(org, %{cm_id: 101, name: "Attendance", metric: :suma})
      campus!(org, %{cm_id: 1, name: "A"})

      {_tools, registry} =
        AshAi.Tools.build_tools_and_registry(otp_app: :reportes_cm, tools: @tools)

      %{
        registry: registry,
        ctx: %{actor: Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")}
      }
    end

    test "omitted or null optional arguments are accepted", %{registry: r, ctx: ctx} do
      assert {:ok, _, _} = r["categories"].(%{}, ctx)
      assert {:ok, _, _} = r["network_status"].(%{"input" => %{}}, ctx)

      assert {:ok, _, _} =
               r["network_status"].(%{"input" => %{"week" => nil, "category" => nil}}, ctx)

      assert {:ok, _, _} = r["missing_reports"].(%{"input" => %{"week" => "2026-11-16"}}, ctx)

      assert {:ok, _, _} =
               r["weekly_series"].(
                 %{"input" => %{"campus" => "A", "weeks" => 3, "category" => nil, "week" => nil}},
                 ctx
               )
    end

    test "recent_reports defaults a missing or null limit to 10", %{registry: r, ctx: ctx} do
      assert {:ok, _, _} = r["recent_reports"].(%{"input" => %{"campus" => "A"}}, ctx)

      assert {:ok, _, _} =
               r["recent_reports"].(%{"input" => %{"campus" => "A", "limit" => nil}}, ctx)
    end

    test "required arguments and bounds produce useful errors", %{registry: r, ctx: ctx} do
      assert {:error, msg} =
               r["weekly_series"].(%{"input" => %{"campus" => "A", "weeks" => 27}}, ctx)

      assert msg =~ "weeks" and msg =~ "less than or equal to"

      assert {:error, msg} =
               r["weekly_series"].(%{"input" => %{"campus" => "A", "weeks" => 0}}, ctx)

      assert msg =~ "weeks"
      assert {:error, msg} = r["weekly_series"].(%{"input" => %{"weeks" => 3}}, ctx)
      assert msg =~ "campus"

      assert {:error, msg} =
               r["recent_reports"].(%{"input" => %{"campus" => "A", "limit" => 21}}, ctx)

      assert msg =~ "limit"
      assert {:error, msg} = r["network_status"].(%{"input" => %{"week" => "nope"}}, ctx)
      assert msg =~ "week"
      assert {:error, msg} = r["campus_health"].(%{"input" => %{"campus" => "Nope"}}, ctx)
      assert msg =~ "Campus not found or no access"
    end

    test "no actor means no data", %{registry: r} do
      assert {:error, msg} = r["categories"].(%{}, %{})
      assert msg =~ "authenticated user"
    end
  end

  describe "attendance classification: state and reason come from one rule table" do
    defp weeks(values) do
      for {v, i} <- Enum.with_index(values), v != nil do
        %{monday: Date.add(@m, -7 * i), asistencia: v, captured: true, parts: %{}}
      end
    end

    @cases [
      {:no_data, :no_attendance_record, []},
      {:no_history, :trend_not_computable, [100, 100]},
      {:no_history, :reference_average_zero, [10, 0, 0, 0, 0, 0]},
      {:incomplete, :gap_in_reference_weeks, [100, 100, 100, 100, nil, 100, 100]},
      {:deteriorating, :sustained_decline, [40, 50, 60, 70, 80, 90, 100, 100]},
      {:recovering, :down_trend_with_recent_rises, [93, 90, 86, 100, 100, 100, 100, 100]},
      {:deteriorating, :down_trend_below_reference, [70, 80, 90, 100, 100, 100, 100]},
      {:watch, :down_trend, [111, 69, 91, 117, 94, 93, 131, 106]},
      {:strong, :up_trend_at_or_above_reference, [120, 110, 100, 90, 80, 70, 60]},
      {:watch, :up_trend_below_reference, [80, 110, 100, 90, 80, 70, 60, 50]},
      {:improving, :flat_trend_above_reference, [133, 80, 68, 80, 61, 95, 131, 94]},
      {:watch, :flat_trend_below_reference, [73, 140, 73, 73, 86, 93, 112, 94]},
      {:stable, :within_normal_range, [100, 100, 100, 100, 100, 100, 100]}
    ]

    for {state, reason, values} <- @cases do
      test "#{state} / #{reason}" do
        m = Metrics.campus(weeks(unquote(values)))
        assert {m.health, m.reason} == {unquote(state), unquote(reason)}
      end
    end

    test "a zero reference average is a recorded reference; only its percentage is undefined" do
      m = Metrics.campus(weeks([10, 0, 0, 0, 0, 0]))
      assert m.reference.avg == 0
      assert m.reference.weeks == 4
      assert m.avg_diff_pct == nil
      assert m.reference.to == Date.add(@m, -7) and m.reference.from == Date.add(@m, -28)
    end

    test "the trend reports the weeks it actually used" do
      m = Metrics.campus(weeks([100, 100, 100, 100, 100, 100, 100]))
      assert %{weeks: 7, from: from, to: to} = m.trend
      assert to == @m and from == Date.add(@m, -42)
    end

    test "insufficient history has no trend and is no_history" do
      m = Metrics.campus(weeks([100, 90]))
      assert m.trend == nil and m.health == :no_history
    end
  end

  describe "categories, series and health through the tools" do
    setup do
      org = organization!()
      category!(org, %{cm_id: 101, name: "Attendance", metric: :suma})
      category!(org, %{cm_id: 103, name: "Guests", metric: :none, synonyms: ["Visitors"]})

      category!(org, %{
        cm_id: 200,
        name: "Offerings",
        format: "currency",
        kind: "Money",
        synonyms: ["Giving"]
      })

      category!(org, %{cm_id: 300, name: "Salvations", kind: "Decisions", metric: :none})
      category!(org, %{cm_id: 301, name: "Online", parent_cm_id: 300, metric: :none})
      category!(org, %{cm_id: 302, name: "Retreat", active: false, metric: :none})

      for {id, n} <- [{1, "A"}, {2, "B"}], do: campus!(org, %{cm_id: id, name: n})
      [a, _b] = Enum.map(1..2, &campus_id(org, &1))

      %{
        org: org,
        admin: Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1"),
        pastor_a: Accounts.ensure_pastor!("a@iglesia.mx", "supersecreta1", [a]),
        nobody: Accounts.ensure_pastor!("n@iglesia.mx", "supersecreta1", [])
      }
    end

    defp campus_id(org, cm_id) do
      ReportesCm.Setup.Campus
      |> Ash.read!(authorize?: false)
      |> Enum.find(&(&1.organization_id == org.id and &1.cm_id == cm_id))
      |> Map.fetch!(:id)
    end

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

    defp cat(res, name), do: Enum.find(res.categories, &(&1.name == name))

    test "the catalog carries configured metadata and infers nothing", %{admin: admin} do
      assert {:ok, res} = Assistant.categories(actor: admin)
      assert res.currency == ReportesCm.Setup.currency()

      assert %{unit: "currency", currency: cur, attendance: "none", kind: "Money"} =
               cat(res, "Offerings")

      assert cur == res.currency
      assert %{unit: "count", currency: nil, attendance: "suma"} = cat(res, "Attendance")
      assert cat(res, "Guests").synonyms == ["Visitors"]
      assert %{children: ["Online"], notes: [_]} = cat(res, "Salvations")
      assert %{parent: "Salvations"} = cat(res, "Online")
      assert %{active: false, notes: [_]} = cat(res, "Retreat")
    end

    test "series metadata: canonical category, unit, period, order", %{org: org, admin: admin} do
      rec!(org, 1, 200, 0, 900)
      assert {:ok, s} = Queries.weekly_series(admin, "A", 3, "giving", @m)
      assert %{name: "Offerings", unit: "currency", currency: _} = s.category
      assert s.order == "newest_first"
      assert s.period == %{from: Date.add(@m, -14), to: @m, weeks: 3}

      assert [%{value: 900.0, recorded: true}, %{value: nil, recorded: false}, _] = s.weeks
      assert Enum.map(s.weeks, & &1.monday) == [@m, Date.add(@m, -7), Date.add(@m, -14)]
    end

    test "attendance series names attendance and an explicit zero stays 0", %{
      org: org,
      admin: admin
    } do
      rec!(org, 1, 101, 0, 0)
      assert {:ok, s} = Queries.weekly_series(admin, "A", 2, nil, @m)
      assert %{name: "Attendance", unit: "count"} = s.category
      assert [%{value: zero, recorded: true}, %{value: nil, recorded: false}] = s.weeks
      assert zero == 0
    end

    test "an inactive category keeps its historical records", %{org: org, admin: admin} do
      rec!(org, 1, 302, 2, 14)
      assert {:ok, s} = Queries.weekly_series(admin, "A", 4, "Retreat", @m)
      assert s.category.active == false
      assert Enum.map(s.weeks, & &1.value) == [nil, nil, 14.0, nil]
    end

    test "a parent returns only what was recorded under it; children are never summed", %{
      org: org,
      admin: admin
    } do
      rec!(org, 1, 301, 0, 7)
      assert {:ok, s} = Queries.weekly_series(admin, "A", 1, "Salvations", @m)
      assert [%{value: nil, recorded: false}] = s.weeks
      assert s.category.children == ["Online"]

      rec!(org, 1, 300, 0, 2)
      assert {:ok, s} = Queries.weekly_series(admin, "A", 1, "Salvations", @m)
      assert [%{value: 2.0}] = s.weeks
      assert {:ok, n} = Queries.network_status(admin, @m, "Salvations")
      assert n.category_total.total == 2.0
      assert n.category_total.category.name == "Salvations"
    end

    test "a canonical name outranks another category's synonym", %{org: org, admin: admin} do
      category!(org, %{cm_id: 500, name: "Newcomers", metric: :none, synonyms: ["Guests"]})
      rec!(org, 1, 103, 0, 4)
      rec!(org, 1, 500, 0, 9)

      assert {:ok, g} = Queries.weekly_series(admin, "A", 1, "guests", @m)
      assert g.category.name == "Guests" and hd(g.weeks).value == 4.0
      assert {:ok, n} = Queries.weekly_series(admin, "A", 1, "Newcomers", @m)
      assert hd(n.weeks).value == 9.0
    end

    test "a synonym shared by two categories is ambiguous", %{org: org, admin: admin} do
      category!(org, %{cm_id: 501, name: "Newcomers", metric: :none, synonyms: ["Fresh"]})
      category!(org, %{cm_id: 502, name: "Returning", metric: :none, synonyms: ["Fresh"]})
      assert {:error, e} = Queries.weekly_series(admin, "A", 1, "fresh", @m)
      assert Exception.message(e) =~ "Ambiguous"
    end

    test "a currency category never counts toward attendance, whatever its metric", %{
      org: org,
      admin: admin
    } do
      category!(org, %{
        cm_id: 600,
        name: "Tithes",
        format: "currency",
        kind: "Money",
        metric: :suma
      })

      rec!(org, 1, 600, 0, 500)
      rec!(org, 1, 101, 0, 30)

      {:ok, res} = Assistant.categories(actor: admin)
      assert %{attendance: "none", unit: "currency"} = cat(res, "Tithes")
      assert {:ok, n} = Queries.network_status(admin, @m, nil)
      assert n.totals.asistencia == 30.0
    end

    test "every category's attendance field follows Metrics.bucket/1", %{admin: admin} do
      {:ok, res} = Assistant.categories(actor: admin)

      for c <- ReportesCm.Setup.Category |> Ash.read!(authorize?: false) do
        assert cat(res, c.name).attendance == to_string(Metrics.bucket(c) || :none)
      end
    end

    test "the catalog reads configuration only, never records", %{org: org, admin: admin} do
      rec!(org, 1, 101, 0, 30)
      me = self()

      :telemetry.attach(
        "catalog-#{inspect(me)}",
        [:reportes_cm, :repo, :query],
        fn _, _, meta, _ -> if self() == me, do: send(me, {:query, meta.source}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach("catalog-#{inspect(me)}") end)
      assert {:ok, _} = Assistant.categories(actor: admin)

      sources =
        for _ <- 1..20, reduce: [] do
          acc ->
            receive do
              {:query, s} -> [s | acc]
            after
              0 -> acc
            end
        end

      refute "cm_records" in sources
      refute "campuses" in sources
    end

    test "a recorded zero total is valid; no record is null", %{org: org, admin: admin} do
      rec!(org, 1, 101, 0, 0)
      assert {:ok, n} = Queries.network_status(admin, @m, nil)
      assert n.totals.asistencia == 0 and n.coverage.recorded == 1
      assert {:ok, n} = Queries.network_status(admin, @m, "Guests")
      assert n.category_total.total == nil
    end

    test "unknown and ambiguous categories are clear errors", %{admin: admin, org: org} do
      assert {:error, e} = Queries.weekly_series(admin, "A", 1, "Nope", @m)
      assert Exception.message(e) =~ "Category not found. Available: "

      category!(org, %{cm_id: 400, name: "Online", metric: :none})
      assert {:error, e} = Queries.weekly_series(admin, "A", 1, "online", @m)
      assert Exception.message(e) =~ "Ambiguous"
    end

    test "campus_health separates requested and last recorded week and exposes the evidence", %{
      org: org,
      admin: admin
    } do
      for {v, i} <- Enum.with_index([40, 50, 60, 70, 80, 90, 100, 100]) do
        rec!(org, 1, 101, i + 1, v)
      end

      assert {:ok, h} = Queries.campus_health(admin, "A", @m)
      assert h.requested_week == @m
      assert h.last_recorded_week == Date.add(@m, -7)
      assert h.recorded_this_week == false
      assert h.current == nil and h.last_recorded_attendance == 40
      assert {h.health, h.reason} == {:deteriorating, :sustained_decline}
      assert %{label: :down, weeks: 8} = h.trend
      assert h.trend.pct < -25
      assert h.reference_weeks == 4
      assert h.reference_to == Date.add(@m, -14)
      assert h.reference_from == Date.add(@m, -35)
      assert h.history_gap == false

      assert {:ok, past} = Queries.campus_health(admin, "A", Date.add(@m, -7))
      assert past.recorded_this_week and past.current == 40.0
    end

    test "a campus with no attendance has no_data", %{admin: admin} do
      assert {:ok, h} = Queries.campus_health(admin, "B", @m)
      assert {h.health, h.reason} == {:no_data, :no_attendance_record}
      assert h.reference_avg == nil and h.trend == nil
    end

    test "invalid arguments are rejected by the action", %{admin: admin} do
      assert {:error, _} = Assistant.weekly_series("A", 0, nil, actor: admin)
      assert {:error, _} = Assistant.weekly_series("A", 27, nil, actor: admin)
      assert {:error, _} = Assistant.recent_reports("A", 21, actor: admin)
      assert {:error, _} = Assistant.network_status("not-a-date", actor: admin)
    end

    test "recent_reports defaults to 10 when limit is omitted", %{admin: admin} do
      input =
        Ash.ActionInput.for_action(ReportesCm.Assistant.Insights, :recent_reports, %{campus: "A"},
          actor: admin
        )

      assert input.valid?
      assert input.arguments.limit == 10
    end

    test "scope: out-of-scope campus, no campus and no actor are safe", %{
      pastor_a: p,
      nobody: nobody,
      org: org,
      admin: admin
    } do
      rec!(org, 1, 101, 0, 10)
      rec!(org, 2, 101, 0, 99)

      assert {:error, e1} = Queries.campus_health(p, "B", @m)
      assert {:error, e2} = Queries.campus_health(p, "Nope", @m)
      assert Exception.message(e1) == Exception.message(e2)
      assert {:error, _} = Queries.weekly_series(p, "B", 2, nil, @m)

      assert {:ok, n} = Queries.network_status(p, @m, nil)
      assert n.totals.asistencia == 10.0 and n.coverage == %{recorded: 1, active: 1}
      assert {:ok, %{campuses: []}} = Queries.missing_reports(p, @m)

      assert {:ok, z} = Queries.network_status(nobody, @m, nil)
      assert z.totals.asistencia == nil and z.coverage == %{recorded: 0, active: 0}
      assert {:error, _} = Queries.campus_health(nobody, "A", @m)
      assert {:ok, %{categories: [_ | _]}} = Assistant.categories(actor: nobody)

      assert {:error, _} = Assistant.categories(authorize?: true)
      assert {:ok, _} = Assistant.categories(actor: admin)
    end
  end

  describe "without WhatsApp configured" do
    test "tools work on an organization with no WhatsApp settings" do
      org =
        organization!(%{
          waha_url: nil,
          waha_api_key: nil,
          waha_session: nil,
          waha_webhook_secret: nil,
          report_chat_id: nil
        })

      assert org.waha_url == nil and org.report_chat_id == nil
      category!(org, %{cm_id: 101, name: "Attendance", metric: :suma})
      campus!(org, %{cm_id: 1, name: "A"})

      CmRecord
      |> Ash.Changeset.for_create(:upsert, %{
        organization_id: org.id,
        cm_id: 1,
        campus_cm_id: 1,
        category_cm_id: 101,
        service_at: DateTime.new!(Date.add(@m, 3), ~T[15:00:00]),
        value: 12
      })
      |> Ash.create!(authorize?: false)

      admin = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
      assert {:ok, %{categories: [_]}} = Assistant.categories(actor: admin)
      assert {:ok, n} = Queries.network_status(admin, @m, nil)
      assert n.totals.asistencia == 12.0
      assert {:ok, %{weeks: [%{value: 12.0}]}} = Queries.weekly_series(admin, "A", 1, nil, @m)
    end
  end

  describe "evaluation fixtures stay answerable (deterministic mirror of questions.exs)" do
    test "the facts the eval criteria expect still come out of the tools" do
      %{admin: admin, pastor: pastor} = ReportesCm.AssistantFixtures.seed!()

      assert {:ok, n} = Queries.network_status(admin, @m, nil)
      assert n.totals.asistencia == 25 and n.coverage == %{recorded: 2, active: 3}
      assert {:ok, %{campuses: ["Este"]}} = Queries.missing_reports(admin, @m)
      assert {:ok, %{campuses: d}} = Queries.declining_campuses(admin, @m)
      assert "Sur" in Enum.map(d, & &1.name)
      assert {:ok, s} = Queries.weekly_series(admin, "Sur", 4, nil, @m)
      assert Enum.map(s.weeks, & &1.value) == [5, 6, 7, 8]
      assert {:ok, p} = Queries.weekly_series(pastor, "Norte", 8, nil, @m)
      assert 13 in Enum.map(p.weeks, &trunc(&1.value))
      assert {:ok, pn} = Queries.network_status(pastor, @m, nil)
      assert pn.totals.asistencia == 20
    end
  end
end
