defmodule ReportesCmWeb.PageController do
  use ReportesCmWeb, :controller

  # Auth on /admin sends signed-out users to sign-in.
  def home(conn, _params), do: redirect(conn, to: ~p"/admin")
end
