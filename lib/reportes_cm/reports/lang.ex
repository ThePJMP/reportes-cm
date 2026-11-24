defmodule ReportesCm.Reports.Lang do
  @moduledoc "Runs leader-facing text generation in the organization's language."

  def run(org, fun), do: Gettext.with_locale(ReportesCmWeb.Gettext, org.language, fun)
end
