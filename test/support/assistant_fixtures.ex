defmodule ReportesCm.AssistantFixtures do
  @moduledoc "Synthetic network for assistant tests: Norte rises, Sur drops, Este does not report."

  import ReportesCm.SetupFixtures

  alias ReportesCm.{Accounts, Setup}
  alias ReportesCm.Reports.CmRecord

  @monday ~D[2026-11-16]

  def seed! do
    org = organization!()
    norte = campus!(org, %{cm_id: 1, name: "Norte"})
    campus!(org, %{cm_id: 2, name: "Sur"})
    campus!(org, %{cm_id: 3, name: "Este"})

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

    for {cm, vals} <- [{1, [20, 19, 18, 17, 16, 15, 14, 13]}, {2, [5, 6, 7, 8, 9, 10, 11, 12]}],
        {v, i} <- Enum.with_index(vals) do
      CmRecord
      |> Ash.Changeset.for_create(:upsert, %{
        organization_id: org.id,
        cm_id: cm * 1000 + i,
        campus_cm_id: cm,
        category_cm_id: 102,
        service_at: DateTime.new!(Date.add(@monday, -7 * i + 3), ~T[15:00:00]),
        value: v
      })
      |> Ash.create!(authorize?: false)
    end

    %{
      org: org,
      admin: Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1"),
      pastor: Accounts.ensure_pastor!("pastor@iglesia.mx", "supersecreta1", [norte.id])
    }
  end
end
