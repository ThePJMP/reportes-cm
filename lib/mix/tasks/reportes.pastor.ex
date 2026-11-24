defmodule Mix.Tasks.Reportes.Pastor do
  @shortdoc "Creates or updates a pastor with the campuses they can see"
  @moduledoc """
  Creates (or updates) a pastor. The password goes in `PASTOR_PASSWORD`. Campuses are
  given by their Church Metrics id.

      PASTOR_PASSWORD=... mix reportes.pastor email@example.com 12 34
  """
  use Mix.Task

  require Ash.Query

  @impl Mix.Task
  def run([email | cm_ids]) when cm_ids != [] do
    Mix.Task.run("app.start")

    password =
      System.get_env("PASTOR_PASSWORD") ||
        Mix.raise("Set PASTOR_PASSWORD (minimum 8 characters)")

    cm_ids = Enum.map(cm_ids, &String.to_integer/1)

    campuses =
      ReportesCm.Setup.Campus
      |> Ash.Query.filter(cm_id in ^cm_ids)
      |> Ash.read!(authorize?: false)

    if length(campuses) != length(cm_ids),
      do: Mix.raise("Some campus does not exist: #{inspect(cm_ids)}")

    case ReportesCm.Accounts.ensure_pastor(email, password, Enum.map(campuses, & &1.id)) do
      {:ok, _} ->
        Mix.shell().info("Pastor ready: #{email} (#{Enum.map_join(campuses, ", ", & &1.name)})")

      {:error, :is_admin} ->
        Mix.raise("#{email} is already an administrator; not demoting")
    end
  end

  def run(_),
    do:
      Mix.raise(
        "Uso: PASTOR_PASSWORD=... mix reportes.pastor correo@dominio.com CM_ID [CM_ID...]"
      )
end
