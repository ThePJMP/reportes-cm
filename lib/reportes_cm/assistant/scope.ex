defmodule ReportesCm.Assistant.Scope do
  @moduledoc "Which campuses an assistant user can see: the admin all; a pastor, their own."

  require Ash.Query

  alias ReportesCm.Setup.Campus

  @doc "`:all` for admin; otherwise the `cm_id`s of their campuses (`[]` if none)."
  def campus_cm_ids(%{role: :admin}), do: :all
  def campus_cm_ids(%{campus_ids: []}), do: []
  def campus_cm_ids(nil), do: []

  def campus_cm_ids(%{campus_ids: ids}) do
    Campus
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.cm_id)
  end
end
