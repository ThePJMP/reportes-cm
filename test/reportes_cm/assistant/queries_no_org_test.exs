defmodule ReportesCm.Assistant.QueriesNoOrgTest do
  @moduledoc "Before the organization exists (fresh install) the queries answer empty instead of crashing."
  use ReportesCm.DataCase, async: true

  alias ReportesCm.Accounts
  alias ReportesCm.Assistant.Queries

  setup do
    %{admin: Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")}
  end

  test "network_status and missing_reports are empty", %{admin: admin} do
    assert {:ok, %{sin_datos: true, campuses: []}} = Queries.network_status(admin, nil)
    assert {:ok, %{campuses: []}} = Queries.missing_reports(admin, nil)
    assert {:ok, %{campuses: []}} = Queries.declining_campuses(admin, nil)
  end

  test "asking about a campus or an unknown category is an error, not a crash", %{admin: admin} do
    assert {:error, _} = Queries.campus_health(admin, "Norte")
    assert {:error, _} = Queries.network_status(admin, nil, "Bautizos")
  end
end
