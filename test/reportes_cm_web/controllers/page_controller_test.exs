defmodule ReportesCmWeb.PageControllerTest do
  use ReportesCmWeb.ConnCase

  test "without an admin, / and /sign-in lead to the onboarding", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/")) == "/admin/onboarding"
    assert redirected_to(get(conn, "/sign-in")) == "/admin/onboarding"
  end

  test "GET /", %{conn: conn} do
    ReportesCm.Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Peace of mind from prototype to production"
  end
end
