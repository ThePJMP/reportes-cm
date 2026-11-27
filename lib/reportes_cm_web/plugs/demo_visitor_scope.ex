defmodule ReportesCmWeb.Plugs.DemoVisitorScope do
  @moduledoc "Demo mode only: refreshes a returning visitor's campus scope (`Demo.Mode.sync_visitor/1`)."

  def init(opts), do: opts

  def call(conn, _opts) do
    with true <- ReportesCm.Demo.Mode.enabled?(),
         %{} = user <- conn.assigns[:current_user] do
      Plug.Conn.assign(conn, :current_user, ReportesCm.Demo.Mode.sync_visitor(user))
    else
      _ -> conn
    end
  end
end
