defmodule ReportesCm.Assistant.ScopeTest do
  use ReportesCm.DataCase, async: true

  alias ReportesCm.Accounts
  alias ReportesCm.Assistant.Scope

  setup do
    org = ReportesCm.SetupFixtures.organization!()
    a = ReportesCm.SetupFixtures.campus!(org, %{cm_id: 1, name: "Norte"})
    b = ReportesCm.SetupFixtures.campus!(org, %{cm_id: 2, name: "Sur"})
    %{a: a, b: b}
  end

  test "admin sees everything" do
    admin = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    assert Scope.campus_cm_ids(admin) == :all
  end

  test "pastor sees only their campuses", %{a: a} do
    pastor = Accounts.ensure_pastor!("pastor@iglesia.mx", "supersecreta1", [a.id])
    refute ReportesCm.Accounts.admin?(pastor)
    assert Scope.campus_cm_ids(pastor) == [1]
  end

  test "pastor without campuses sees nothing" do
    pastor = Accounts.ensure_pastor!("pastor2@iglesia.mx", "supersecreta1", [])
    assert Scope.campus_cm_ids(pastor) == []
  end

  test "ensure_pastor! never promotes an admin down or up" do
    admin = Accounts.ensure_admin!("a@iglesia.mx", "supersecreta1")
    assert {:error, :is_admin} = Accounts.ensure_pastor("a@iglesia.mx", "supersecreta1", [])
    assert Scope.campus_cm_ids(admin) == :all
  end
end
