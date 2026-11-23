defmodule ReportesCmWeb.PageController do
  use ReportesCmWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
