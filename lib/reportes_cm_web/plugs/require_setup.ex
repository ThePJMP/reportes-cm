defmodule ReportesCmWeb.Plugs.RequireSetup do
  @moduledoc """
  First boot: while no administrator exists, the entry points (`/` and sign-in)
  lead to the setup wizard. The other routes already redirect to sign-in.
  """
  import Plug.Conn

  @entry_paths ["/", "/sign-in"]

  def init(opts), do: opts

  def call(%{request_path: path} = conn, _opts) when path in @entry_paths do
    if ReportesCm.Accounts.admin_exists?() do
      conn
    else
      conn |> Phoenix.Controller.redirect(to: "/admin/onboarding") |> halt()
    end
  end

  def call(conn, _opts), do: conn
end
