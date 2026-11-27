defmodule ReportesCmWeb.PageController do
  use ReportesCmWeb, :controller

  alias ReportesCm.Demo.Mode

  # Auth on /admin sends signed-out users to sign-in.
  def home(conn, _params), do: redirect(conn, to: ~p"/admin")

  # Health check: 200 when the database answers, 503 otherwise. Creates no session or visitor.
  def health(conn, _params) do
    case Ecto.Adapters.SQL.query(ReportesCm.Repo, "SELECT 1") do
      {:ok, _} -> send_resp(conn, 200, "ok")
      _ -> send_resp(conn, 503, "database unavailable")
    end
  end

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
