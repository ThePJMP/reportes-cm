defmodule ReportesCm.DemoTest do
  use ReportesCm.DataCase, async: false

  import ReportesCm.SetupFixtures

  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.{Mapping, Parser}
  alias ReportesCm.Setup.{Campus, Category}

  test "seeds only the requested number of groups (20 for quick tests)" do
    org = organization!()
    n = ReportesCm.Demo.size(:test)

    assert n == 20
    assert %{groups: ^n} = ReportesCm.Demo.seed!(org, n)
    assert length(Ash.read!(Campus, authorize?: false)) == 20
  end

  test "seeds 40 New York groups, once, and the parser finds them by code" do
    org = organization!()

    assert %{groups: 40, categories_and_roles: true} = ReportesCm.Demo.seed!(org)
    assert %{categories_and_roles: false} = ReportesCm.Demo.seed!(org)

    campuses = Ash.read!(Campus, authorize?: false)
    assert length(campuses) == 40

    assert Enum.all?(
             campuses,
             &(&1.city == "New York" and &1.latitude > 40.5 and &1.longitude < -73.7)
           )

    assert length(Ash.read!(Category, authorize?: false)) == 7

    mapping = Mapping.load(org)

    assert {:ok, %{"groups" => [%{"group" => "SG 040", "roles" => %{"c9003" => 3}}]}} =
             Parser.parse("SG 040\n3 first timers\n12 adults", mapping)

    assert {:ok, %{"groups" => [%{"group" => "SG 7"}]}} =
             Parser.parse("SG 7\n1 apprentice\n3 first timers", mapping)
  end

  describe "characterization (pre-NYC)" do
    test "a seeded campus carries alias, Thursday 20:00 service time and every detail field" do
      org = organization!()
      ReportesCm.Demo.seed!(org, 5)

      campus =
        Campus |> Ash.read!(authorize?: false) |> Enum.find(&(&1.aliases == ["SG 001", "SG 1"]))

      assert %{
               cm_timezone: "America/New_York",
               address: "Washington Heights, New York, NY",
               city: "New York",
               postal_code: "10033",
               notes: "Demo data"
             } = campus

      assert is_float(campus.latitude) and is_float(campus.longitude)
      assert is_binary(campus.host_name)
      assert campus.host_phone =~ ~r/^917\d{7}$/

      [st | _] = Ash.read!(ReportesCm.Setup.ServiceTime, authorize?: false)
      assert st.day_of_week == 4
      assert to_string(st.time_of_day) =~ "20:00"
      assert st.cm_timezone == "America/New_York"

      before = {campus.latitude, campus.longitude}
      ReportesCm.Demo.seed!(org, 5)
      again = Ash.get!(Campus, campus.id, authorize?: false)
      assert before == {again.latitude, again.longitude}
    end

    test "categories are seeded only when the org has none, and are not overwritten" do
      org = organization!()
      assert %{categories_and_roles: true} = ReportesCm.Demo.seed!(org, 1)

      names = Category |> Ash.read!(authorize?: false) |> Enum.map(& &1.name) |> Enum.sort()

      assert names ==
               Enum.sort([
                 "Attendance",
                 "Attendance - Kids",
                 "First-Time Guests",
                 "Salvations",
                 "Rededications",
                 "Contributions",
                 "Emerging Leaders"
               ])

      assert %{categories_and_roles: false} = ReportesCm.Demo.seed!(org, 1)
      assert length(Ash.read!(Category, authorize?: false)) == 7
    end
  end

  describe "history" do
    defp sg_campus!(org, n, cm_id) do
      group = Enum.at(ReportesCm.Demo.Zones.groups(), n - 1)

      ReportesCm.Setup.upsert_service_time!(
        %{
          organization_id: org.id,
          cm_id: cm_id + 1000,
          campus_cm_id: cm_id,
          day_of_week: 4,
          time_of_day: "20:00:00",
          cm_timezone: "America/New_York"
        },
        authorize?: false
      )

      ReportesCm.Setup.upsert_campus!(
        %{
          organization_id: org.id,
          cm_id: cm_id,
          name: group.name,
          cm_timezone: "America/New_York"
        },
        authorize?: false
      )
      |> ReportesCm.Setup.map_campus!(%{service_time_cm_id: cm_id + 1000}, authorize?: false)
    end

    defp seed_all_categories!(org) do
      for {name, i} <-
            Enum.with_index(
              Enum.map(ReportesCm.Demo.Curves.keys(), &ReportesCm.Demo.Curves.category_name/1)
            ) do
        ReportesCm.Setup.upsert_category!(
          %{
            organization_id: org.id,
            cm_id: 100 + i,
            name: name,
            format: if(name == "Contributions", do: "currency", else: "number"),
            active: true
          },
          authorize?: false
        )
      end
    end

    test "the ghost group publishes nothing for its last three Thursdays" do
      org = organization!(%{cm_email: "demo@iglesia.mx"})
      seed_all_categories!(org)
      sg_campus!(org, 19, 19)
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:rec, Jason.decode!(body)})
        conn |> Plug.Conn.put_status(201) |> Req.Test.json(%{"id" => 1})
      end)

      assert {:ok, n} = ReportesCm.Demo.backfill_history(org, 14, ~D[2026-11-25])

      dates =
        Stream.repeatedly(fn ->
          receive do
            {:rec, b} -> b["service_date_time"]
          after
            0 -> nil
          end
        end)
        |> Enum.take_while(& &1)

      assert length(dates) == n and n > 0
      assert dates |> Enum.map(&String.slice(&1, 0, 10)) |> Enum.max() == "2026-10-29"
      assert hd(Enum.sort(dates)) =~ "2026-08-20"
    end

    test "backfill_notes never PUTs: a 422 \"already exists\" is skipped" do
      org = organization!(%{cm_email: "demo@iglesia.mx"})
      seed_all_categories!(org)
      sg_campus!(org, 11, 11)

      Req.Test.stub(Client, fn conn ->
        case conn.method do
          "GET" ->
            Req.Test.json(conn, [])

          "POST" ->
            conn
            |> Plug.Conn.put_status(422)
            |> Req.Test.json(%{"errors" => %{"base" => ["A note already exists with id 77"]}})
        end
      end)

      assert {:ok, %{created: 0, skipped: skipped, failed: 0}} =
               ReportesCm.Demo.backfill_notes(org, 14, ~D[2026-11-25])

      assert skipped > 5
    end

    test "backfill_notes is create-only and idempotent when the window shifts" do
      org = organization!(%{cm_email: "demo@iglesia.mx"})
      seed_all_categories!(org)
      sg_campus!(org, 11, 11)
      {:ok, store} = Agent.start_link(fn -> [] end)

      Req.Test.stub(Client, fn conn ->
        case conn.method do
          "GET" ->
            # like CM: a Thursday-evening note sits one week above History.week_reference/1
            week = conn.query_params["week_reference"] |> String.to_integer()

            Req.Test.json(
              conn,
              Agent.get(store, fn notes ->
                Enum.filter(notes, fn n ->
                  {:ok, dt, _} = DateTime.from_iso8601(n["service_date_time"])

                  ReportesCm.ChurchMetrics.History.week_reference(DateTime.to_date(dt)) + 1 ==
                    week
                end)
              end)
            )

          "POST" ->
            {:ok, body, conn} = Plug.Conn.read_body(conn)
            b = Jason.decode!(body)

            note = %{
              "id" => System.unique_integer([:positive]),
              "campus" => %{"id" => b["campus_id"]},
              "service_date_time" => b["service_date_time"]
            }

            Agent.update(store, &[note | &1])
            conn |> Plug.Conn.put_status(201) |> Req.Test.json(note)
        end
      end)

      assert {:ok, %{created: n, preserved: 0}} =
               ReportesCm.Demo.backfill_notes(org, 14, ~D[2026-11-25])

      assert n > 5

      assert {:ok, %{created: 0, preserved: ^n, skipped: 0, failed: 0}} =
               ReportesCm.Demo.backfill_notes(org, 14, ~D[2026-11-25])

      # window two Thursdays later: old notes preserved, only the new Thursday is created
      assert {:ok, %{created: new, preserved: kept}} =
               ReportesCm.Demo.backfill_notes(org, 14, ~D[2026-12-02])

      assert new in 1..2 and kept >= n - 2
    end

    test "backfill_notes publishes one note per campus and week, skipping silent ones" do
      org = organization!(%{cm_email: "demo@iglesia.mx"})
      seed_all_categories!(org)
      sg_campus!(org, 11, 11)
      sg_campus!(org, 19, 19)
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        if conn.method == "GET" do
          Req.Test.json(conn, [])
        else
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_pid, {:note, conn.request_path, Jason.decode!(body)})
          conn |> Plug.Conn.put_status(201) |> Req.Test.json(%{"id" => 1})
        end
      end)

      assert {:ok, %{created: n}} = ReportesCm.Demo.backfill_notes(org, 14, ~D[2026-11-25])
      assert n > 5

      notes =
        Stream.repeatedly(fn ->
          receive do
            {:note, "/api/v1/notes.json", b} -> b
          after
            0 -> nil
          end
        end)
        |> Enum.take_while(& &1)

      assert length(notes) == n

      assert Enum.all?(
               notes,
               &(is_binary(&1["text"]) and &1["text"] != "" and &1["campus_id"] in [11, 19])
             )

      assert Enum.uniq_by(notes, &{&1["campus_id"], &1["service_date_time"]}) |> length() == n

      # Thursday 20:00 New York is already Friday in UTC (00:00Z in summer, 01:00Z in winter)
      assert Enum.all?(notes, &(&1["service_date_time"] =~ ~r/T0[01]:00:00Z$/))

      refute Enum.any?(
               notes,
               &(&1["campus_id"] == 19 and &1["service_date_time"] > "2026-10-30T99")
             )
    end

    test "a failure other than 'already exists' stops the backfill" do
      org = organization!(%{cm_email: "demo@iglesia.mx"})
      seed_all_categories!(org)
      sg_campus!(org, 3, 3)

      Req.Test.stub(Client, fn conn ->
        conn |> Plug.Conn.put_status(429) |> Req.Test.json(%{"error" => "rate limited"})
      end)

      assert {:error, {:http, 429, _}} = ReportesCm.Demo.backfill_history(org, 14, ~D[2026-11-25])
    end

    test "seed_history! adds nothing where CM-synced records already exist" do
      org = organization!()
      seed_all_categories!(org)
      sg_campus!(org, 3, 3)
      full = ReportesCm.Demo.seed_history!(org, 14, ~D[2026-11-25])
      ReportesCm.Repo.query!("update cm_records set cm_id = cm_id + 90000000")
      ReportesCm.Demo.seed_history!(org, 14, ~D[2026-11-25])
      assert length(Ash.read!(ReportesCm.Reports.CmRecord, authorize?: false)) == full
    end

    test "seed_history! writes the same history locally, once" do
      org = organization!()
      seed_all_categories!(org)
      sg_campus!(org, 3, 3)
      sg_campus!(org, 19, 19)

      n = ReportesCm.Demo.seed_history!(org, 14, ~D[2026-11-25])
      assert n > 14 * 7
      assert length(Ash.read!(ReportesCm.Reports.CmRecord, authorize?: false)) == n
      assert ReportesCm.Demo.seed_history!(org, 14, ~D[2026-11-25]) == n
      assert length(Ash.read!(ReportesCm.Reports.CmRecord, authorize?: false)) == n
    end
  end

  describe "in a Church Metrics demo account" do
    @creds %{email: "demo@iglesia.mx", api_key: "k"}

    defp stub_cm(existing) do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        if conn.method == "GET" do
          Req.Test.json(conn, existing)
        else
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          body = Jason.decode!(body)
          send(test_pid, {:post, conn.request_path, body})

          conn
          |> Plug.Conn.put_status(201)
          |> Req.Test.json(%{"id" => System.unique_integer([:positive])})
        end
      end)
    end

    defp posts(acc \\ []) do
      receive do
        {:post, path, body} -> posts([{path, body} | acc])
      after
        0 -> Enum.reverse(acc)
      end
    end

    test "creates in CM only the categories that are missing" do
      stub_cm([%{"id" => 1, "name" => "Attendance"}, %{"id" => 2, "name" => "Contributions"}])

      assert :ok = ReportesCm.Demo.ensure_categories_in_cm(@creds)

      names = for {"/api/v1/categories.json", b} <- posts(), do: b["name"]

      assert Enum.sort(names) ==
               Enum.sort([
                 "Attendance - Kids",
                 "First-Time Guests",
                 "Salvations",
                 "Rededications",
                 "Emerging Leaders"
               ])
    end

    test "creates a campus and a Thursday service time per group, skipping the ones that exist" do
      stub_cm([%{"slug" => "SG001"}])

      assert {:ok, %{created: 39, existing: 1}} = ReportesCm.Demo.create_in_cm(@creds)

      posts = posts()
      campuses = for {"/api/v1/campuses.json", b} <- posts, do: b
      times = for {"/api/v1/service_times.json", b} <- posts, do: b

      assert length(campuses) == 39
      assert length(times) == 39
      assert %{slug: _} = %{slug: hd(campuses)["slug"]}
      assert "SG001" not in Enum.map(campuses, & &1["slug"])

      assert %{"description" => "SG 002 Lower East Side", "active" => true} =
               Enum.find(campuses, &(&1["slug"] == "SG002"))

      assert Enum.all?(
               times,
               &(&1["day_of_week"] == 4 and &1["time_of_day"] == "2000-01-01T20:00:00Z")
             )
    end

    test "backfills eight Thursdays of history for synced SG campuses" do
      org = organization!(%{cm_email: "demo@iglesia.mx"})
      stub_cm([])

      st =
        ReportesCm.Setup.upsert_service_time!(
          %{
            organization_id: org.id,
            cm_id: 77,
            campus_cm_id: 5,
            day_of_week: 4,
            time_of_day: "20:00:00",
            cm_timezone: "Bogota"
          },
          authorize?: false
        )

      ReportesCm.Setup.upsert_campus!(
        %{organization_id: org.id, cm_id: 5, name: "SG 003 Astoria", cm_timezone: "Bogota"},
        authorize?: false
      )
      |> ReportesCm.Setup.map_campus!(%{service_time_cm_id: st.cm_id}, authorize?: false)

      ReportesCm.Setup.upsert_category!(
        %{organization_id: org.id, cm_id: 9, name: "Attendance", format: "number", active: true},
        authorize?: false
      )

      ReportesCm.Setup.upsert_category!(
        %{
          organization_id: org.id,
          cm_id: 10,
          name: "Contributions",
          format: "currency",
          active: true
        },
        authorize?: false
      )

      assert {:ok, 16} = ReportesCm.Demo.backfill_history(org, 8, ~D[2026-11-23])

      bodies = for {"/api/v1/records.json", b} <- posts(), do: b
      assert length(bodies) == 16
      assert Enum.all?(bodies, &(&1["campus_id"] == 5 and &1["value"] >= 0))

      dates = bodies |> Enum.map(& &1["service_date_time"]) |> Enum.sort()
      assert hd(dates) == "2026-10-01T20:00:00Z"
      assert List.last(dates) == "2026-11-19T20:00:00Z"
    end

    test "history backfill tolerates records that already exist (422)" do
      org = organization!(%{cm_email: "demo@iglesia.mx"})

      Req.Test.stub(Client, fn conn ->
        conn
        |> Plug.Conn.put_status(422)
        |> Req.Test.json(%{"errors" => %{"base" => ["A record already exists with id 1"]}})
      end)

      ReportesCm.Setup.upsert_service_time!(
        %{
          organization_id: org.id,
          cm_id: 77,
          campus_cm_id: 5,
          day_of_week: 4,
          time_of_day: "20:00:00",
          cm_timezone: "Bogota"
        },
        authorize?: false
      )

      ReportesCm.Setup.upsert_campus!(
        %{organization_id: org.id, cm_id: 5, name: "SG 003 Astoria", cm_timezone: "Bogota"},
        authorize?: false
      )
      |> ReportesCm.Setup.map_campus!(%{service_time_cm_id: 77}, authorize?: false)

      ReportesCm.Setup.upsert_category!(
        %{organization_id: org.id, cm_id: 9, name: "Attendance", format: "number", active: true},
        authorize?: false
      )

      assert {:ok, 0} = ReportesCm.Demo.backfill_history(org, 8, ~D[2026-11-23])
    end

    test "decorates synced campuses by name" do
      org = organization!()

      campus =
        ReportesCm.Setup.upsert_campus!(
          %{organization_id: org.id, cm_id: 5, name: "SG 003 Astoria"},
          authorize?: false
        )

      assert 1 = ReportesCm.Demo.decorate!(org)

      assert %{aliases: ["SG 003", "SG 3"], city: "New York"} =
               Ash.get!(Campus, campus.id, authorize?: false)
    end
  end
end
