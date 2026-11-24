defmodule ReportesCm.ChurchMetrics.CampusesTest do
  use ReportesCm.DataCase, async: false

  import ReportesCm.SetupFixtures

  alias ReportesCm.ChurchMetrics.{Campuses, Client}
  alias ReportesCm.Setup.{Campus, ServiceTime}

  @attrs %{name: "GP 101 SM 22", day_of_week: 4, time_of_day: "20:00", timezone: "Bogota"}

  setup do
    Req.Test.set_req_test_to_shared()
    on_exit(&Req.Test.set_req_test_to_private/0)
    %{org: organization!()}
  end

  # Answers 201 with an id per POST and records each request.
  defp stub_cm(fail_on \\ nil) do
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:cm, conn.method, conn.request_path, Jason.decode!(body)})

      if conn.request_path == fail_on do
        Plug.Conn.send_resp(conn, 422, "{}")
      else
        conn
        |> Plug.Conn.put_status(if conn.method == "POST", do: 201, else: 200)
        |> Req.Test.json(%{"id" => 555})
      end
    end)
  end

  test "creates the campus and its service time in CM and saves both here", %{org: org} do
    stub_cm()

    assert {:ok, %{cm_id: 555, name: "GP 101 SM 22", service_time_cm_id: 555}} =
             Campuses.create(org, @attrs)

    assert_received {:cm, "POST", "/api/v1/campuses.json",
                     %{
                       "slug" => "GP101SM22",
                       "description" => "GP 101 SM 22",
                       "timezone" => "Bogota",
                       "active" => true
                     }}

    assert_received {:cm, "POST", "/api/v1/service_times.json",
                     %{
                       "campus_id" => 555,
                       "day_of_week" => 4,
                       "time_of_day" => "2000-01-01T20:00:00Z"
                     }}

    assert [%{time_of_day: "20:00:00", day_of_week: 4}] =
             Ash.read!(ServiceTime, authorize?: false)
  end

  test "nothing is saved when CM rejects the campus", %{org: org} do
    stub_cm("/api/v1/campuses.json")

    assert {:error, {:http, 422, _}} = Campuses.create(org, @attrs)
    assert Ash.read!(Campus, authorize?: false) == []
  end

  test "keeps the campus when only the service time fails", %{org: org} do
    stub_cm("/api/v1/service_times.json")

    assert {:error, {:service_time, %{cm_id: 555}, _}} = Campuses.create(org, @attrs)
    assert [%{name: "GP 101 SM 22"}] = Ash.read!(Campus, authorize?: false)
  end

  test "rejects a blank name or a bad time without calling CM", %{org: org} do
    Req.Test.stub(Client, fn _ -> flunk("no debía llamar a CM") end)

    assert {:error, :invalid} = Campuses.create(org, %{@attrs | name: "  "})
    assert {:error, :invalid} = Campuses.create(org, %{@attrs | time_of_day: "tarde"})
    assert {:error, :invalid} = Campuses.create(org, %{@attrs | day_of_week: nil})
  end

  test "deactivates in CM and here", %{org: org} do
    stub_cm()
    {:ok, campus} = Campuses.create(org, @attrs)

    assert {:ok, %{active: false}} = Campuses.deactivate(org, campus)
    assert_received {:cm, "PUT", "/api/v1/campuses/555.json", %{"active" => false}}
  end
end
