defmodule ReportesCmWeb.Plugs.RequireSetup do
  @moduledoc """
  Primer arranque: mientras no exista un administrador, la entrada (`/` e inicio de
  sesión) lleva al asistente de configuración. El resto de rutas ya redirige a sign-in.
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
