defmodule ReportesCm.Reports.WeeklySummaryTest do
  use ReportesCm.DataCase, async: true
  use Oban.Testing, repo: ReportesCm.Repo

  import Swoosh.TestAssertions

  import ReportesCm.SetupFixtures

  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.{CmRecord, WeeklySummary}
  alias ReportesCm.Reports.Workers.WeeklySummary, as: Worker
  alias ReportesCm.Setup
  alias ReportesCm.WhatsApp.Waha

  # Weeks going back from Monday 2026-11-16; each campus sets one leaders value per week.
  defp seed!(org, campus_cm_id, values) do
    for {v, i} <- values |> Enum.reverse() |> Enum.with_index() do
      CmRecord
      |> Ash.Changeset.for_create(:upsert, %{
        organization_id: org.id,
        cm_id: campus_cm_id * 1000 + i,
        campus_cm_id: campus_cm_id,
        category_cm_id: 102,
        service_at: DateTime.new!(Date.add(~D[2026-11-16], -7 * i + 3), ~T[15:00:00]),
        value: v
      })
      |> Ash.create!(authorize?: false)
    end
  end

  setup do
    org = organization!(%{language: "es"})

    for {id, name} <- [{518, "SG 518"}, {94, "SG 94"}] do
      Setup.upsert_campus!(%{organization_id: org.id, cm_id: id, name: name}, authorize?: false)
    end

    Setup.upsert_category!(
      %{
        organization_id: org.id,
        cm_id: 102,
        name: "Líderes",
        metric: :suma,
        kind: "Attendance",
        format: "number"
      },
      authorize?: false
    )

    seed!(org, 518, [10, 11, 12, 13, 14, 15, 16, 17])
    %{org: org}
  end

  test "builds the last complete week with totals, health and who did not report", %{org: org} do
    text = WeeklySummary.build(org, ~D[2026-11-23])

    assert text =~ "Resumen semanal"
    assert text =~ "_16 nov – 22 nov_"
    assert text =~ "*Asistencia total: 17*"
    assert text =~ "*Reportaron 1 de 2 campus*"
    assert text =~ "*Sin registro de asistencia*\n- SG 94"
    assert text =~ "*Fuertes*\n- SG 518: 17 (▲ 1)"
  end

  test "an independent category is queryable but is not added to the summary", %{org: org} do
    Setup.upsert_category!(
      %{organization_id: org.id, cm_id: 103, name: "Invitados", metric: :none, format: "number"},
      authorize?: false
    )

    CmRecord
    |> Ash.Changeset.for_create(:upsert, %{
      organization_id: org.id,
      cm_id: 999_001,
      campus_cm_id: 518,
      category_cm_id: 103,
      service_at: DateTime.new!(~D[2026-11-19], ~T[15:00:00]),
      value: 7
    })
    |> Ash.create!(authorize?: false)

    text = WeeklySummary.build(org, ~D[2026-11-23])

    assert text =~ "*Asistencia total: 17*"
    assert text =~ "- Líderes: 17"
    refute text =~ "Invitados"
  end

  describe "coverage that differs between weeks" do
    defp record!(org, campus, weeks_before_16_nov, value) do
      CmRecord
      |> Ash.Changeset.for_create(:upsert, %{
        organization_id: org.id,
        cm_id: System.unique_integer([:positive]),
        campus_cm_id: campus,
        category_cm_id: 102,
        service_at:
          DateTime.new!(Date.add(~D[2026-11-16], -7 * weeks_before_16_nov + 3), ~T[15:00:00]),
        value: value
      })
      |> Ash.create!(authorize?: false)
    end

    test "a campus that only reported last week is not shown as a drop", %{org: org} do
      # 518: 16 -> 17. 94 reported only the previous week (8): recorded totals 24 -> 17.
      record!(org, 94, 1, 8)
      text = WeeklySummary.build(org, ~D[2026-11-23])

      assert text =~ "*Asistencia total: 17*"
      assert text =~ "▲ +1 (+6%) vs semana anterior"
      assert text =~ "campus con registro en ambas semanas: 1"
      refute text =~ "▼"
      assert text =~ "*Sin registro de asistencia*\n- SG 94"
    end

    test "a stale campus is listed as without record, not under its old health state", %{org: org} do
      for {v, i} <- Enum.with_index([30, 40, 50, 60, 70, 80, 90, 100]),
          do: record!(org, 94, 3 + i, v)

      text = WeeklySummary.build(org, ~D[2026-11-23])
      assert text =~ "*Sin registro de asistencia*\n- SG 94"
      refute text =~ "SG 94:"
    end
  end

  test "nil when the week has no data", %{org: org} do
    assert WeeklySummary.build(org, ~D[2026-06-01]) == nil
  end

  test "due only on the configured weekday at 8:00 local" do
    org = %{summary_day: 1, timezone: "America/Cancun"}
    # Monday 2026-11-23 08:00 Cancún (UTC-5) = 13:00 UTC
    assert Worker.due?(org, ~U[2026-11-23 13:00:00Z])
    refute Worker.due?(org, ~U[2026-11-23 14:00:00Z])
    refute Worker.due?(org, ~U[2026-11-24 13:00:00Z])
    refute Worker.due?(%{org | summary_day: nil}, ~U[2026-11-23 13:00:00Z])
    assert Worker.due?(%{org | summary_day: 0}, ~U[2026-11-22 13:00:00Z])
  end

  test "the worker syncs history and posts the summary to the group", %{org: org} do
    {:ok, _} = org |> Ash.Changeset.for_update(:update, %{summary_day: 1}) |> Ash.update()
    test_pid = self()
    Req.Test.stub(Client, &Req.Test.json(&1, []))

    Req.Test.stub(Waha, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:waha, Jason.decode!(body)})
      Req.Test.json(conn, %{"id" => "x"})
    end)

    assert :ok = perform_job(Worker, %{}, scheduled_at: ~U[2026-11-23 13:00:00Z])
    assert_enqueued(worker: Worker, args: %{"org_id" => org.id})

    assert :ok =
             perform_job(Worker, %{"org_id" => org.id}, scheduled_at: ~U[2026-11-23 13:00:00Z])

    assert_received {:waha, %{"chatId" => "120363000000000001@g.us", "text" => text}}
    assert text =~ "Resumen semanal"

    # fuera de horario no manda nada
    assert :ok = perform_job(Worker, %{}, scheduled_at: ~U[2026-11-23 15:00:00Z])
    refute_received {:waha, _}
    assert [_] = all_enqueued(worker: Worker)
  end

  test "without a WhatsApp group the summary goes by email to the active admins only", %{org: org} do
    {:ok, org} =
      org
      |> Ash.Changeset.for_update(:update, %{summary_day: 1, report_chat_id: nil})
      |> Ash.update()

    Req.Test.stub(Client, &Req.Test.json(&1, []))
    ReportesCm.Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    ReportesCm.Accounts.ensure_pastor!("pastor@iglesia.mx", "supersecreta1", [])

    assert :ok = perform_job(Worker, %{}, scheduled_at: ~U[2026-11-23 13:00:00Z])
    assert_enqueued(worker: Worker, args: %{"org_id" => org.id})

    assert :ok =
             perform_job(Worker, %{"org_id" => org.id}, scheduled_at: ~U[2026-11-23 13:00:00Z])

    assert_email_sent(fn email ->
      email.to == [{"", "admin@iglesia.mx"}] and email.text_body =~ "Asistencia total: 17" and
        not (email.text_body =~ "*")
    end)

    refute_email_sent(to: "pastor@iglesia.mx")
  end
end
