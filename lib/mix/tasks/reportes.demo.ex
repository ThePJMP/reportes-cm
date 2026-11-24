defmodule Mix.Tasks.Reportes.Demo do
  @shortdoc "Crea 100 grupos pequeños de prueba en Cancún"
  @moduledoc """
  Carga datos de prueba en la organización ya configurada (después del asistente):
  100 grupos pequeños en Cancún con alias «GP 001»… y, si faltan, categorías y roles.
  Se puede repetir sin duplicar.

      mix reportes.demo
  """
  use Mix.Task

  @impl Mix.Task
  def run(_) do
    Mix.Task.run("app.start")

    case Ash.read!(ReportesCm.Setup.Organization, authorize?: false) do
      [org | _] ->
        %{groups: n, categories_and_roles: roles?} = ReportesCm.Demo.seed!(org)
        Mix.shell().info("#{n} grupos listos en «#{org.name}»#{if roles?, do: " (con roles)"}.")

      [] ->
        Mix.raise("Aún no hay organización: completa el asistente en /admin/onboarding.")
    end
  end
end
