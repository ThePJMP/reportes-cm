defmodule ReportesCm.Demo.ReportsTest do
  use ReportesCm.DataCase, async: false

  import ReportesCm.SetupFixtures
  require Ash.Query

  alias ReportesCm.Demo.{Curves, Reports, Zones}
  alias ReportesCm.Reports.{Report, ReportRecord}
  alias ReportesCm.Setup.Leader

  @today ~D[2026-11-25]

  defp seeded_org! do
    org = organization!()

    for {key, i} <- Enum.with_index(Curves.keys()) do
      ReportesCm.Setup.upsert_category!(
        %{
          organization_id: org.id,
          cm_id: 100 + i,
          name: Curves.category_name(key),
          format: "number",
          kind: "number",
          active: true
        },
        authorize?: false
      )
    end

    for g <- Zones.groups() do
      ReportesCm.Setup.upsert_service_time!(
        %{
          organization_id: org.id,
          cm_id: g.n + 1000,
          campus_cm_id: g.n,
          day_of_week: 4,
          time_of_day: "20:00:00",
          cm_timezone: "America/New_York"
        },
        authorize?: false
      )

      ReportesCm.Setup.upsert_campus!(
        %{organization_id: org.id, cm_id: g.n, name: g.name, cm_timezone: "America/New_York"},
        authorize?: false
      )
      |> ReportesCm.Setup.map_campus!(%{service_time_cm_id: g.n + 1000}, authorize?: false)
    end

    org
  end

  defp counts do
    %{
      reports: length(Ash.read!(Report, authorize?: false)),
      records: length(Ash.read!(ReportRecord, authorize?: false)),
      leaders: length(Ash.read!(Leader, authorize?: false))
    }
  end

  test "seeds leaders, reports and records, idempotently, without Oban jobs" do
    org = seeded_org!()

    assert %{leaders: 51, reports: reports, records: records} = Reports.seed!(org, 14, @today)
    assert reports in 450..650
    assert records > 1500

    first = counts()
    assert first.leaders == 51
    assert Enum.count(Ash.read!(Report, authorize?: false), &(&1.status == :needs_review)) == 2
    assert Repo.aggregate(Oban.Job, :count) == 0

    assert %{reports: 0, records: 0} = Reports.seed!(org, 14, @today)
    assert counts() == first
  end

  test "the assistant sees Bay Ridge notes with leader names; the ghost goes quiet" do
    org = seeded_org!()
    Reports.seed!(org, 14, @today)

    ghost = Enum.find(Zones.groups(), &(&1.profile == :ghost))
    ghost_campus = ghost.n

    late =
      ReportRecord
      |> Ash.Query.filter(campus_cm_id == ^ghost_campus and date > ^~D[2026-10-29])
      |> Ash.read!(authorize?: false)

    assert late == []

    admin = ReportesCm.Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")

    assert {:ok, %{reports: reports}} =
             ReportesCm.Assistant.recent_reports("SG 011 Bay Ridge", 10, actor: admin)

    assert length(reports) >= 3
    assert Enum.all?(reports, & &1.leader_name)
  end

  test "reset_local! wipes this org's demo rows, keeps categories and other orgs" do
    org = seeded_org!()
    other = seeded_org!()
    Reports.seed!(org, 14, @today)
    ReportesCm.Demo.seed_history!(org, 14, @today)

    assert %{campuses: 40} = ReportesCm.Demo.reset_local!(org)

    for r <- [ReportesCm.Setup.Campus, Report, Leader, ReportesCm.Reports.CmRecord] do
      assert Ash.count!(from_org(r, org), authorize?: false) == 0
    end

    assert Ash.count!(ReportRecord, authorize?: false) == 0
    assert Ash.count!(from_org(ReportesCm.Setup.Category, org), authorize?: false) == 7
    assert Ash.count!(from_org(ReportesCm.Setup.Campus, other), authorize?: false) == 40
  end

  test "seed! on CM-synced campuses adds no fake duplicates and does not crash" do
    org = seeded_org!()

    assert %{reports: %{reports: r}} = ReportesCm.Demo.seed!(org)
    assert r > 0
    assert Ash.count!(from_org(ReportesCm.Setup.Campus, org), authorize?: false) == 40
    assert %{reports: 0} = ReportesCm.Demo.seed!(org).reports
  end

  test "seed! adds the missing English categories to an org that already has others" do
    org = organization!()

    ReportesCm.Setup.upsert_category!(
      %{organization_id: org.id, cm_id: 1, name: "Asistencia", kind: "number", format: "number"},
      authorize?: false
    )

    ReportesCm.Demo.seed!(org, 3)

    names =
      from_org(ReportesCm.Setup.Category, org)
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.name)

    assert "Asistencia" in names and "Salvations" in names and length(names) == 8
  end

  test "burnout Harlem and declining Bay Ridge keep a single leader" do
    org = seeded_org!()
    Reports.seed!(org, 14, @today)

    values =
      Ash.read!(ReportesCm.Setup.LeaderIdentifier, authorize?: false) |> Enum.map(& &1.value)

    refute "1212556015@c.us" in values
    refute "1212556011@c.us" in values
  end

  defp from_org(resource, org), do: Ash.Query.filter(resource, organization_id == ^org.id)
end
