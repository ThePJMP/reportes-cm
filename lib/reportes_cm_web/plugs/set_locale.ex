defmodule ReportesCmWeb.Plugs.SetLocale do
  @moduledoc "Applies the organization's UI language to the request (LiveViews do it in `LiveUserAuth`)."

  def init(opts), do: opts

  def call(conn, _opts) do
    Gettext.put_locale(ReportesCmWeb.Gettext, ReportesCm.Setup.language())
    conn
  end
end
