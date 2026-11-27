defmodule ReportesCmWeb.PageControllerTest do
  use ReportesCmWeb.ConnCase

  test "without an admin, / and /sign-in lead to the onboarding", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/")) == "/admin/onboarding"
    assert redirected_to(get(conn, "/sign-in")) == "/admin/onboarding"
  end

  test "GET /", %{conn: conn} do
    ReportesCm.Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    assert redirected_to(get(conn, ~p"/")) == "/admin"
  end

  test "GET /health is public and creates no session", %{conn: conn} do
    conn = get(conn, "/health")
    assert response(conn, 200) == "ok"
    assert get_resp_header(conn, "set-cookie") == []
  end
end
