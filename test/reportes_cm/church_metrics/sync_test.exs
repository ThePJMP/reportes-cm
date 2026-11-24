defmodule ReportesCm.ChurchMetrics.SyncTest do
  @moduledoc """
  T2 — Sincronizar campuses, categorías y service times de una organización
  desde Church Metrics a la copia local. Nada está fijo en el código: lo que
  la iglesia tenga en Church Metrics es lo que se puede mapear.
  """
  use ReportesCm.DataCase, async: true
  require Ash.Query

  import ReportesCm.SetupFixtures

  alias ReportesCm.ChurchMetrics.{Client, Sync}
  alias ReportesCm.Setup.{Campus, Category, ServiceTime}

  @campuses [
    %{
      "id" => 518,
      "slug" => "SG518",
      "description" => "SG 518",
      "timezone" => "Mexico City",
      "active" => true
    },
    %{
      "id" => 94,
      "slug" => "SG94",
      "description" => "SG 94",
      "timezone" => "Mexico City",
      "active" => true
    }
  ]

  @categories [
    %{"id" => 102, "name" => "Líderes", "format" => "number", "kind" => "Attendance"},
    %{"id" => 103, "name" => "Jóvenes", "format" => "number", "kind" => "Attendance"}
  ]

  @service_times [
    %{
      "id" => 9518,
      "day_of_week" => 4,
      "time_of_day" => "2000-01-01T20:00:00Z",
      "timezone" => "Mexico City",
      "campus" => %{"id" => 518}
    }
  ]

  defp stub_api(data) do
    Req.Test.stub(Client, fn conn ->
      body =
        case conn.request_path do
          "/api/v1/campuses.json" -> data.campuses
          "/api/v1/categories.json" -> data.categories
          "/api/v1/service_times.json" -> data.service_times
        end

      Req.Test.json(conn, body)
    end)
  end

  defp read(resource, org),
    do:
      resource
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.Query.sort(cm_id: :asc)
      |> Ash.read!(authorize?: false)

  setup do
    %{org: organization!()}
  end

  test "creates local copies with Church Metrics ids", %{org: org} do
    stub_api(%{campuses: @campuses, categories: @categories, service_times: @service_times})

    assert {:ok, %{campuses: 2, categories: 2, service_times: 1}} = Sync.run(org)

    assert [
             %{cm_id: 94, name: "SG 94"},
             %{cm_id: 518, name: "SG 518", cm_timezone: "Mexico City"}
           ] =
             read(Campus, org)

    assert [%{cm_id: 102, name: "Líderes"}, %{cm_id: 103, name: "Jóvenes"}] = read(Category, org)

    assert [%{cm_id: 9518, campus_cm_id: 518, day_of_week: 4, time_of_day: "20:00:00"}] =
             read(ServiceTime, org)
  end

  test "a campus with an empty description is named by its slug (real accounts do this)", %{
    org: org
  } do
    campuses = Enum.map(@campuses, &Map.put(&1, "description", ""))
    stub_api(%{campuses: campuses, categories: @categories, service_times: @service_times})

    assert {:ok, _} = Sync.run(org)
    assert [%{name: "SG94"}, %{name: "SG518"}] = read(Campus, org)
  end

  test "parent categories are stored with their children and left out of the mapping", %{org: org} do
    categories = [
      %{
        "id" => 1,
        "name" => "Asistencia",
        "kind" => "Attendance",
        "format" => "number",
        "parent_id" => nil
      },
      %{
        "id" => 2,
        "name" => "Líderes",
        "kind" => "Attendance",
        "format" => "number",
        "parent_id" => 1
      }
    ]

    stub_api(%{campuses: @campuses, categories: categories, service_times: @service_times})
    assert {:ok, _} = Sync.run(org)

    assert [%{cm_id: 1, parent_cm_id: nil}, %{cm_id: 2, parent_cm_id: 1}] =
             Enum.sort_by(read(Category, org), & &1.cm_id)

    assert [%{cm_id: 2, name: "Líderes"}] = ReportesCm.Reports.Mapping.load(org).categories
  end

  test "a campus with exactly one service time gets it as default", %{org: org} do
    stub_api(%{campuses: @campuses, categories: @categories, service_times: @service_times})
    {:ok, _} = Sync.run(org)

    campuses = Map.new(read(Campus, org), &{&1.cm_id, &1})
    assert campuses[518].service_time_cm_id == 9518
    assert campuses[94].service_time_cm_id == nil
  end

  test "running it twice does not duplicate and keeps the admin's mapping", %{org: org} do
    stub_api(%{campuses: @campuses, categories: @categories, service_times: @service_times})
    {:ok, _} = Sync.run(org)

    [sg94, _] = read(Campus, org)
    ReportesCm.Setup.map_campus!(sg94, %{aliases: ["Célula 94"]}, authorize?: false)

    renamed = List.update_at(@campuses, 1, &Map.put(&1, "description", "SG 94 Centro"))
    stub_api(%{campuses: renamed, categories: @categories, service_times: @service_times})
    {:ok, _} = Sync.run(org)

    assert [%{cm_id: 94, name: "SG 94 Centro", aliases: ["Célula 94"]}, %{cm_id: 518}] =
             read(Campus, org)

    assert length(read(Category, org)) == 2
  end

  test "what disappeared from Church Metrics is marked inactive, not deleted", %{org: org} do
    stub_api(%{campuses: @campuses, categories: @categories, service_times: @service_times})
    {:ok, _} = Sync.run(org)

    stub_api(%{
      campuses: Enum.take(@campuses, 1),
      categories: @categories,
      service_times: @service_times
    })

    {:ok, _} = Sync.run(org)

    # Only SG 518 is left in Church Metrics.
    assert [%{cm_id: 94, active: false}, %{cm_id: 518, active: true}] = read(Campus, org)
  end

  test "only touches its own organization", %{org: org} do
    other = organization!()
    stub_api(%{campuses: @campuses, categories: @categories, service_times: @service_times})
    {:ok, _} = Sync.run(org)

    assert read(Campus, other) == []
  end

  test "an API error leaves the local copy untouched", %{org: org} do
    stub_api(%{campuses: @campuses, categories: @categories, service_times: @service_times})
    {:ok, _} = Sync.run(org)

    Req.Test.stub(Client, &Plug.Conn.send_resp(&1, 401, "Unauthorized"))
    assert {:error, :unauthorized} = Sync.run(org)

    assert length(read(Campus, org)) == 2
    assert Enum.all?(read(Campus, org), & &1.active)
  end
end
