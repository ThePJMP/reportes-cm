defmodule ReportesCm.Assistant.Scope do
  @moduledoc "Qué campus puede ver un usuario del asistente: el admin todos; el pastor, los suyos."

  require Ash.Query

  alias ReportesCm.Setup.Campus

  @doc "`:all` para admin; si no, los `cm_id` de sus campus (`[]` si no tiene)."
  def campus_cm_ids(%{admin: true}), do: :all
  def campus_cm_ids(%{campus_ids: []}), do: []
  def campus_cm_ids(nil), do: []

  def campus_cm_ids(%{campus_ids: ids}) do
    Campus
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.cm_id)
  end
end
