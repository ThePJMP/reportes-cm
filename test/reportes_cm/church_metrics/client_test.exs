defmodule ReportesCm.ChurchMetrics.ClientTest do
  @moduledoc """
  T1 — Cliente de la API de Church Metrics (https://github.com/TangoGroup/churchmetrics-api).
  Sin red: `Req.Test` responde en lugar de churchmetrics.com.
  """
  use ExUnit.Case, async: true

  alias ReportesCm.ChurchMetrics.Client

  @creds %{email: "admin@iglesia.mx", api_key: "cm-key"}

  defp stub(fun), do: Req.Test.stub(Client, fun)

  describe "authentication and format" do
    test "sends X-Auth-User / X-Auth-Key and hits a .json URL under /api/v1" do
      test_pid = self()

      stub(fn conn ->
        send(test_pid, {:req, conn})
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} = Client.list(@creds, :campuses)

      assert_received {:req, conn}
      assert conn.host == "churchmetrics.com"
      assert conn.request_path == "/api/v1/campuses.json"
      assert Plug.Conn.get_req_header(conn, "x-auth-user") == ["admin@iglesia.mx"]
      assert Plug.Conn.get_req_header(conn, "x-auth-key") == ["cm-key"]
    end

    test "maps each resource to its path" do
      test_pid = self()

      stub(fn conn ->
        send(test_pid, {:path, conn.request_path})
        Req.Test.json(conn, [])
      end)

      for {resource, path} <- [
            campuses: "/api/v1/campuses.json",
            categories: "/api/v1/categories.json",
            service_times: "/api/v1/service_times.json"
          ] do
        assert {:ok, []} = Client.list(@creds, resource)
        assert_received {:path, ^path}
      end
    end
  end

  describe "list/3 pagination" do
    test "follows the Link rel=next header until there is none" do
      stub(fn conn ->
        case conn.query_string do
          "per_page=200" ->
            conn
            |> Plug.Conn.put_resp_header(
              "link",
              ~s(<https://churchmetrics.com/api/v1/campuses.json?page=2&per_page=100>; rel="next", ) <>
                ~s(<https://churchmetrics.com/api/v1/campuses.json?page=2&per_page=100>; rel="last")
            )
            |> Req.Test.json([%{"id" => 1, "description" => "CJ 518"}])

          "page=2&per_page=100" ->
            Req.Test.json(conn, [%{"id" => 2, "description" => "CJ 94"}])
        end
      end)

      assert {:ok, [%{"id" => 1}, %{"id" => 2}]} = Client.list(@creds, :campuses)
    end

    test "also follows single-quoted rel='next' (what service_times.json sends)" do
      stub(fn conn ->
        case conn.query_string do
          "per_page=200" ->
            conn
            |> Plug.Conn.put_resp_header(
              "link",
              "<https://churchmetrics.com/api/v1/service_times.json?page=2>; rel='next'"
            )
            |> Req.Test.json([%{"id" => 1}])

          "page=2" ->
            Req.Test.json(conn, [%{"id" => 2}])
        end
      end)

      assert {:ok, [%{"id" => 1}, %{"id" => 2}]} = Client.list(@creds, :service_times)
    end

    test "an error on any page fails the whole listing" do
      stub(fn conn ->
        case conn.query_string do
          "per_page=200" ->
            conn
            |> Plug.Conn.put_resp_header(
              "link",
              ~s(<https://churchmetrics.com/api/v1/campuses.json?page=2>; rel="next")
            )
            |> Req.Test.json([%{"id" => 1}])

          _ ->
            Plug.Conn.send_resp(conn, 500, "boom")
        end
      end)

      assert {:error, {:http, 500, _}} = Client.list(@creds, :campuses)
    end
  end

  describe "create_record/2" do
    @record %{
      category_id: 103,
      campus_id: 518,
      service_time_id: 9518,
      service_date_time: "2026-11-20T20:00:00Z",
      service_timezone: "Mexico City",
      value: 6,
      replaces: true
    }

    test "POSTs /records.json with a JSON body and returns the created record" do
      test_pid = self()

      stub(fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:req, conn, Jason.decode!(body)})

        conn
        |> Plug.Conn.put_status(201)
        |> Req.Test.json(%{"id" => 777, "value" => 6, "week_reference" => 2600})
      end)

      assert {:ok, %{"id" => 777}} = Client.create_record(@creds, @record)

      assert_received {:req, conn, body}
      assert conn.method == "POST"
      assert conn.request_path == "/api/v1/records.json"

      assert [content_type] = Plug.Conn.get_req_header(conn, "content-type")
      assert content_type =~ "application/json"

      assert body == %{
               "category_id" => 103,
               "campus_id" => 518,
               "service_time_id" => 9518,
               "service_date_time" => "2026-11-20T20:00:00Z",
               "service_timezone" => "Mexico City",
               "value" => 6,
               "replaces" => true
             }
    end

    test "422 returns the API errors" do
      stub(fn conn ->
        conn
        |> Plug.Conn.put_status(422)
        |> Req.Test.json(%{"errors" => %{"category" => ["can't be blank"]}})
      end)

      assert {:error, {:http, 422, %{"errors" => _}}} = Client.create_record(@creds, @record)
    end

    test "403 rate limit is reported as :rate_limited" do
      stub(fn conn ->
        conn
        |> Plug.Conn.put_resp_header("x-ratelimit-remaining", "0")
        |> Plug.Conn.send_resp(403, "Forbidden (Rate Limit Exceeded)")
      end)

      assert {:error, :rate_limited} = Client.create_record(@creds, @record)
    end

    test "401 means bad credentials" do
      stub(&Plug.Conn.send_resp(&1, 401, "Unauthorized"))

      assert {:error, :unauthorized} = Client.create_record(@creds, @record)
    end

    test "5xx is an error without retrying inside the client (Oban retries the job)" do
      test_pid = self()

      stub(fn conn ->
        send(test_pid, :attempt)
        Plug.Conn.send_resp(conn, 503, "unavailable")
      end)

      assert {:error, {:http, 503, _}} = Client.create_record(@creds, @record)
      assert_received :attempt
      refute_received :attempt
    end
  end
end
