defmodule ReportesCm.Reports.NotesTest do
  use ExUnit.Case, async: true

  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.Notes

  @creds %{email: "a@b.c", api_key: "k"}
  @campus %{cm_id: 5, service_time_cm_id: 9, time_of_day: "20:00:00", cm_timezone: "Bogota"}

  # Simulates CM: a single note per time slot (id 77), like the real API.
  defp stub_cm(initial) do
    test_pid = self()
    {:ok, agent} = Agent.start_link(fn -> initial end)

    Req.Test.stub(Client, fn conn ->
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      body = if raw == "", do: %{}, else: Jason.decode!(raw)
      send(test_pid, {:cm, conn.method, conn.request_path, body})

      case {conn.method, Agent.get(agent, & &1)} do
        {"POST", nil} ->
          Agent.update(agent, fn _ -> body["text"] end)
          conn |> Plug.Conn.put_status(201) |> Req.Test.json(%{"id" => 77})

        {"POST", _} ->
          conn
          |> Plug.Conn.put_status(422)
          |> Req.Test.json(%{
            "errors" => %{"base" => ["already exists. Please update Note with id 77"]}
          })

        {"GET", text} ->
          Req.Test.json(conn, %{"id" => 77, "text" => text})

        {"PUT", _} ->
          Agent.update(agent, fn _ -> body["text"] end)
          Plug.Conn.send_resp(conn, 204, "")
      end
    end)

    agent
  end

  test "clean/1 strips phones and emails and caps the length" do
    assert Notes.clean("Llamar al 998 123 4567 o a ana@x.mx") == "Llamar al … o a …"
    assert Notes.clean("   ") == nil
    assert String.length(Notes.clean(String.duplicate("a", 900))) == 500
  end

  test "creates the note, then appends to it instead of failing on the second POST" do
    agent = stub_cm(nil)

    assert :ok = Notes.publish(@creds, @campus, ~D[2026-11-19], "Vino una visita")

    assert_received {:cm, "POST", _,
                     %{
                       "campus_id" => 5,
                       "service_time_id" => 9,
                       "service_date_time" => "2026-11-19T20:00:00Z"
                     }}

    assert :ok = Notes.publish(@creds, @campus, ~D[2026-11-19], "Oración por salud")
    assert Agent.get(agent, & &1) == "Vino una visita\nOración por salud"

    # The same note again (retry or correction) is not duplicated.
    assert :ok = Notes.publish(@creds, @campus, ~D[2026-11-19], "Vino una visita")
    assert Agent.get(agent, & &1) == "Vino una visita\nOración por salud"
  end
end
