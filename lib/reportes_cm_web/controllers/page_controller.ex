defmodule ReportesCmWeb.PageController do
  use ReportesCmWeb, :controller

  alias ReportesCm.Demo.Mode

  # Auth on /admin sends signed-out users to sign-in.
  def home(conn, _params), do: redirect(conn, to: ~p"/admin")

  # Demo mode only: every new browser session gets its own read-only visitor (own chat history).
  def demo(conn, _params) do
    cond do
      !Mode.enabled?() ->
        send_resp(conn, 404, "Not found")

      conn.assigns[:current_user] ->
        redirect(conn, to: ~p"/admin")

      true ->
        conn
        |> store_in_session(Mode.visitor!())
        |> redirect(to: ~p"/admin")
    end
  end

  defp store_in_session(conn, user),
    do: AshAuthentication.Plug.Helpers.store_in_session(conn, user)
end
