defmodule ReportesCm.Reports.Mapping do
  @moduledoc "Mapeo de una organización (categorías, roles y campuses), armado desde la BD."

  defstruct [:timezone, categories: [], roles: [], campuses: []]
end
