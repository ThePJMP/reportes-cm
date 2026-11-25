defmodule ReportesCm.DemoTest do
  use ReportesCm.DataCase, async: false

  import ReportesCm.SetupFixtures

  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.{Mapping, Parser}
  alias ReportesCm.Setup.{Campus, Category}

  test "seeds only the requested number of groups (5 for quick tests)" do
    org = organization!()
    n = ReportesCm.Demo.size(:test)

    assert n == 5
    assert %{groups: ^n} = ReportesCm.Demo.seed!(org, n)
    assert length(Ash.read!(Campus, authorize?: false)) == 5
  end

  test "seeds 100 Cancún groups, once, and the parser finds them by code" do
    org = organization!()

    assert %{groups: 100, categories_and_roles: true} = ReportesCm.Demo.seed!(org)
    assert %{categories_and_roles: false} = ReportesCm.Demo.seed!(org)

    campuses = Ash.read!(Campus, authorize?: false)
    assert length(campuses) == 100

    assert Enum.all?(
             campuses,
             &(&1.city == "Cancún" and &1.latitude > 21.0 and &1.longitude < -86.7)
           )

    assert length(Ash.read!(Category, authorize?: false)) == 4

    mapping = Mapping.load(org)

    assert {:ok, %{"groups" => [%{"group" => "GP 042", "roles" => %{"c9002" => 2}}]}} =
             Parser.parse("Reporte GP 042\n2 líderes\n5 jóvenes", mapping)

    assert {:ok, %{"groups" => [%{"group" => "GP 7"}]}} =
             Parser.parse("GP 7\n1 líder\n3 jóvenes", mapping)
  end

  describe "characterization (pre-NYC)" do
    test "a seeded campus carries alias, Thursday 20:00 service time and every detail field" do
      org = organization!()
      ReportesCm.Demo.seed!(org, 5)

      campus =
        Campus |> Ash.read!(authorize?: false) |> Enum.find(&(&1.aliases == ["GP 001", "GP 1"]))

      assert %{
               cm_timezone: "America/Cancun",
               address: "Puerto Juárez, Cancún, Q.R.",
               city: "Cancún",
               postal_code: "77500",
               notes: "Dato de prueba"
             } = campus

      assert is_float(campus.latitude) and is_float(campus.longitude)
      assert is_binary(campus.host_name)
      assert campus.host_phone =~ ~r/^998\d{7}$/

      [st | _] = Ash.read!(ReportesCm.Setup.ServiceTime, authorize?: false)
      assert st.day_of_week == 4
      assert to_string(st.time_of_day) =~ "20:00"
      assert st.cm_timezone == "America/Cancun"

      before = {campus.latitude, campus.longitude}
      ReportesCm.Demo.seed!(org, 5)
      again = Ash.get!(Campus, campus.id, authorize?: false)
      assert before == {again.latitude, again.longitude}
    end

    test "categories are seeded only when the org has none, and are not overwritten" do
      org = organization!()
      assert %{categories_and_roles: true} = ReportesCm.Demo.seed!(org, 1)

      assert Category
             |> Ash.read!(authorize?: false)
             |> Enum.all?(&(&1.kind == "Attendance" and &1.format == "number"))

      assert %{categories_and_roles: false} = ReportesCm.Demo.seed!(org, 1)
      assert length(Ash.read!(Category, authorize?: false)) == 4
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

    test "creates a campus and a Thursday service time per group, skipping the ones that exist" do
      stub_cm([%{"slug" => "GP001"}])

      assert {:ok, %{created: 99, existing: 1}} = ReportesCm.Demo.create_in_cm(@creds)

      posts = posts()
      campuses = for {"/api/v1/campuses.json", b} <- posts, do: b
      times = for {"/api/v1/service_times.json", b} <- posts, do: b

      assert length(campuses) == 99
      assert length(times) == 99
      assert %{slug: _} = %{slug: hd(campuses)["slug"]}
      assert "GP001" not in Enum.map(campuses, & &1["slug"])

      assert %{"description" => "GP 002 SM 22", "active" => true} =
               Enum.find(campuses, &(&1["slug"] == "GP002"))

      assert Enum.all?(
               times,
               &(&1["day_of_week"] == 4 and &1["time_of_day"] == "2000-01-01T20:00:00Z")
             )
    end

    test "backfills eight Thursdays of history for synced GP campuses" do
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
        %{organization_id: org.id, cm_id: 5, name: "GP 003 SM 23", cm_timezone: "Bogota"},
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

      assert {:ok, 8} = ReportesCm.Demo.backfill_history(org, 8, ~D[2026-11-23])

      bodies = for {"/api/v1/records.json", b} <- posts(), do: b
      assert length(bodies) == 8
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
        %{organization_id: org.id, cm_id: 5, name: "GP 003 SM 23", cm_timezone: "Bogota"},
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
          %{organization_id: org.id, cm_id: 5, name: "GP 003 SM 23"},
          authorize?: false
        )

      assert 1 = ReportesCm.Demo.decorate!(org)

      assert %{aliases: ["GP 003", "GP 3"], city: "Cancún"} =
               Ash.get!(Campus, campus.id, authorize?: false)
    end
  end
end
