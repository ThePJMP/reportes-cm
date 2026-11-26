defmodule ReportesCm.Assistant.InsightsTest do
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.{Accounts, Assistant}
  alias ReportesCm.Assistant.Queries
  alias ReportesCm.Reports.CmRecord
  alias ReportesCm.Setup

  @monday ~D[2026-11-16]

  # `values` = attendance per week, most recent first; week i falls i weeks before @monday.
  defp seed!(org, campus_cm_id, values) do
    for {v, i} <- Enum.with_index(values) do
      CmRecord
      |> Ash.Changeset.for_create(:upsert, %{
        organization_id: org.id,
        cm_id: campus_cm_id * 1000 + i,
        campus_cm_id: campus_cm_id,
        category_cm_id: 102,
        service_at: DateTime.new!(Date.add(@monday, -7 * i + 3), ~T[15:00:00]),
        value: v
      })
      |> Ash.create!(authorize?: false)
    end
  end

  setup do
    org = organization!()
    norte = campus!(org, %{cm_id: 1, name: "Norte"})
    Setup.map_campus!(norte, %{aliases: ["SG Norte"]}, authorize?: false)
    sur = campus!(org, %{cm_id: 2, name: "Sur"})
    _vacio = campus!(org, %{cm_id: 3, name: "Este"})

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

    seed!(org, 1, [20, 19, 18, 17, 16, 15, 14, 13])
    seed!(org, 2, [5, 6, 7, 8, 9, 10, 11, 12])

    admin = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    pastor = Accounts.ensure_pastor!("pastor@iglesia.mx", "supersecreta1", [norte.id])
    sin = Accounts.ensure_pastor!("sin@iglesia.mx", "supersecreta1", [])
    %{org: org, admin: admin, pastor: pastor, sin: sin, sur: sur}
  end

  test "no actor, no data" do
    assert {:error, _} = Assistant.network_status(@monday, authorize?: true)
  end

  describe "network_status" do
    test "admin sees every campus that reported", %{admin: admin} do
      assert {:ok, r} = Assistant.network_status(@monday, actor: admin)
      assert r.totals.asistencia == 25
      assert Enum.sort(Enum.map(r.campuses, & &1.name)) == ["Norte", "Sur"]
    end

    test "category adds the network-wide total, scoped to the actor", %{admin: a, pastor: p} do
      assert {:ok, r} = Assistant.network_status(@monday, %{category: "Líderes"}, actor: a)
      assert r.category_total.total == 25
      assert r.category_total.previous_total == 25
      assert Enum.sum(Enum.map(r.campuses, & &1.category_value)) == 25
      assert {:ok, r} = Assistant.network_status(@monday, %{category: "líderes"}, actor: p)
      assert r.category_total.total == 20
      assert {:error, e} = Assistant.network_status(@monday, %{category: "Nope"}, actor: a)
      assert Exception.message(e) =~ "Líderes"
    end

    test "a category it cannot match is kept as a suggestion for the admin", %{admin: a} do
      suggestions = fn -> Ash.read!(Setup.SynonymSuggestion, authorize?: false) end

      assert {:ok, _} = Assistant.network_status(@monday, %{category: "líderes"}, actor: a)
      assert suggestions.() == []

      for category <- ["Nope", " NOPE "] do
        assert {:error, _} = Assistant.network_status(@monday, %{category: category}, actor: a)
      end

      assert [%{text: "nope", category_key: nil, count: 2, status: :pending}] = suggestions.()
    end

    test "pastor sees only their campus", %{pastor: pastor} do
      assert {:ok, r} = Assistant.network_status(@monday, actor: pastor)
      assert Enum.map(r.campuses, & &1.name) == ["Norte"]
      assert r.totals.asistencia == 20
    end

    test "pastor without campuses sees nothing", %{sin: sin} do
      assert {:ok, r} = Assistant.network_status(@monday, actor: sin)
      assert r.campuses == []
      assert r.totals.asistencia == nil
      assert r.coverage == %{recorded: 0, active: 0}
    end

    test "a week nobody reported says no data, not zeros", %{admin: admin} do
      assert {:ok, r} = Assistant.network_status(~D[2025-01-06], actor: admin)
      assert r.captured == []
      assert r.sin_datos == true
    end
  end

  describe "campus_health" do
    test "finds by name or alias, case-insensitively", %{pastor: pastor} do
      assert {:ok, %{campus: "Norte"}} = Assistant.campus_health("sg norte", actor: pastor)

      assert {:ok, %{campus: "Norte", current: 20.0, recorded_this_week: true}} =
               Queries.campus_health(pastor, "sg norte", @monday)
    end

    test "foreign and unknown campuses look the same", %{pastor: pastor} do
      assert {:error, a} = Assistant.campus_health("Sur", actor: pastor)
      assert {:error, b} = Assistant.campus_health("Inventado", actor: pastor)

      # Type `ash_ai` can explain to the model (not the generic UnknownError).
      assert %Ash.Error.Invalid{errors: [%Ash.Error.Action.InvalidArgument{}]} = a
      assert %Ash.Error.Invalid{errors: [%Ash.Error.Action.InvalidArgument{}]} = b

      for e <- [a, b] do
        assert Exception.message(e) =~ "Campus not found or no access"
        refute Exception.message(e) =~ "Sur"
      end
    end
  end

  describe "campus suggestions" do
    test "a campus name it cannot match is kept for the admin; real campuses never are", %{
      admin: admin,
      pastor: pastor
    } do
      suggestions = fn -> Ash.read!(Setup.SynonymSuggestion, authorize?: false) end

      # Found by alias, and a real campus outside the actor's scope: nothing to learn.
      assert {:ok, _} = Assistant.campus_health("sg norte", actor: pastor)
      assert {:error, _} = Assistant.campus_health("Sur", actor: pastor)
      assert suggestions.() == []

      for name <- ["Nortee", " NORTEE "] do
        assert {:error, _} = Assistant.campus_health(name, actor: admin)
      end

      assert [%{text: "nortee", kind: :campus, category_key: nil, count: 2, status: :pending}] =
               suggestions.()
    end

    test "a campus and a category suggestion with the same text do not collide", %{
      admin: admin
    } do
      assert {:error, _} = Assistant.campus_health("Nope", actor: admin)
      assert {:error, _} = Assistant.network_status(@monday, %{category: "Nope"}, actor: admin)

      assert [:campus, :category] =
               Setup.SynonymSuggestion
               |> Ash.read!(authorize?: false)
               |> Enum.map(& &1.kind)
               |> Enum.sort()
    end
  end

  describe "weekly_series" do
    test "returns the requested weeks, most recent first, capped at 26", %{pastor: pastor} do
      assert {:ok, %{weeks: weeks}} = Queries.weekly_series(pastor, "Norte", 3, nil, @monday)
      assert Enum.map(weeks, & &1.value) == [20, 19, 18]
      assert {:ok, %{weeks: many}} = Assistant.weekly_series("Norte", 26, nil, actor: pastor)
      assert length(many) == 26
      assert {:error, _} = Assistant.weekly_series("Norte", 27, nil, actor: pastor)
    end
  end

  describe "declining_campuses and missing_reports" do
    test "declining only lists visible campuses", %{admin: admin, pastor: pastor} do
      assert {:ok, %{campuses: all}} = Assistant.declining_campuses(@monday, actor: admin)
      assert {:ok, %{campuses: mine}} = Assistant.declining_campuses(@monday, actor: pastor)
      assert Enum.all?(mine, &(&1.name == "Norte"))
      assert length(mine) <= length(all)
    end

    test "missing lists active visible campuses without capture", %{admin: admin, pastor: pastor} do
      assert {:ok, %{campuses: m}} = Assistant.missing_reports(@monday, actor: admin)
      assert m == ["Este"]
      assert {:ok, %{campuses: []}} = Assistant.missing_reports(@monday, actor: pastor)
    end
  end
end
