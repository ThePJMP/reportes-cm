defmodule Mix.Tasks.Reportes.Pastor do
  @shortdoc "Crea o actualiza un pastor con los campus que puede ver"
  @moduledoc """
  Crea (o actualiza) un pastor. La contraseña va en `PASTOR_PASSWORD`. Los campus se
  dan por su id de Church Metrics.

      PASTOR_PASSWORD=... mix reportes.pastor correo@dominio.com 12 34
  """
  use Mix.Task

  require Ash.Query

  @impl Mix.Task
  def run([email | cm_ids]) when cm_ids != [] do
    Mix.Task.run("app.start")

    password =
      System.get_env("PASTOR_PASSWORD") ||
        Mix.raise("Define PASTOR_PASSWORD (mínimo 8 caracteres)")

    cm_ids = Enum.map(cm_ids, &String.to_integer/1)

    campuses =
      ReportesCm.Setup.Campus
      |> Ash.Query.filter(cm_id in ^cm_ids)
      |> Ash.read!(authorize?: false)

    if length(campuses) != length(cm_ids),
      do: Mix.raise("Algún campus no existe: #{inspect(cm_ids)}")

    case ReportesCm.Accounts.ensure_pastor(email, password, Enum.map(campuses, & &1.id)) do
      {:ok, _} ->
        Mix.shell().info("Pastor listo: #{email} (#{Enum.map_join(campuses, ", ", & &1.name)})")

      {:error, :is_admin} ->
        Mix.raise("#{email} ya es administrador; no se degrada")
    end
  end

  def run(_),
    do:
      Mix.raise(
        "Uso: PASTOR_PASSWORD=... mix reportes.pastor correo@dominio.com CM_ID [CM_ID...]"
      )
end
