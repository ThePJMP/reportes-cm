defmodule ReportesCm.Assistant.AgentLiveTest do
  # Llama a Anthropic de verdad con datos sintéticos. Solo con `--include live` y ANTHROPIC_API_KEY.
  use ReportesCm.DataCase, async: false
  @moduletag :live

  import ReportesCm.SetupFixtures

  alias ReportesCm.{Accounts, Assistant.Agent, Assistant.Budget, Setup}
  alias ReportesCm.Reports.CmRecord

  test "answers a network question using the tools, scoped to a pastor's campus" do
    Application.put_env(:reportes_cm, Budget, global_monthly_tokens: 1_000_000)
    org = organization!()
    norte = campus!(org, %{cm_id: 1, name: "Norte"})
    campus!(org, %{cm_id: 2, name: "Sur"})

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
        service_at: DateTime.new!(Date.add(~D[2026-11-16], -7 * i + 3), ~T[15:00:00]),
        value: v
      })
      |> Ash.create!(authorize?: false)
    end

    pastor = Accounts.ensure_pastor!("p@iglesia.mx", "supersecreta1", [norte.id])
    q = [%{role: :user, content: "¿Cómo va la asistencia de mis campus y la de Sur?"}]

    assert {:ok, out} = Agent.ask(pastor, q, api_key: System.fetch_env!("ANTHROPIC_API_KEY"))
    IO.puts("\nRESPUESTA: " <> out.answer)
    IO.inspect(Enum.map(out.tool_calls, & &1.name), label: "HERRAMIENTAS")
    IO.inspect(out.usage, label: "USO")
    assert out.tool_calls != []
    assert out.usage.input > 0
  end
end
