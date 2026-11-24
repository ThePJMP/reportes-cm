defmodule Mix.Tasks.Reportes.Demo do
  @shortdoc "Crea 100 grupos pequeños de prueba en Cancún"
  @moduledoc """
  Carga datos de prueba en la organización ya configurada (después del asistente):
  100 grupos pequeños en Cancún con alias «GP 001»… Se puede repetir sin duplicar.

      mix reportes.demo              # solo local, ids ficticios (no toca Church Metrics)
      mix reportes.demo --cm         # muestra qué crearía en la cuenta de CM (no escribe)
      mix reportes.demo --cm --yes   # crea los grupos en CM, sincroniza y les pone alias

  Con `--cm --yes` se escribe en la cuenta de Church Metrics de la organización: úsalo
  solo con una cuenta demo.
  """
  use Mix.Task

  alias ReportesCm.Demo

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")
    {opts, _, _} = OptionParser.parse(args, strict: [cm: :boolean, yes: :boolean])

    case Ash.read!(ReportesCm.Setup.Organization, authorize?: false) do
      [org | _] -> run(org, opts)
      [] -> Mix.raise("Aún no hay organización: completa el asistente en /admin/onboarding.")
    end
  end

  defp run(org, cm: true, yes: true) do
    creds = %{email: org.cm_email, api_key: org.cm_api_key}

    case Demo.create_in_cm(creds) do
      {:ok, %{created: created, existing: existing}} ->
        Mix.shell().info(
          "En CM (#{org.cm_email}): #{created} grupos creados, #{existing} ya estaban."
        )

        {:ok, _} = ReportesCm.ChurchMetrics.Sync.run(org)
        Mix.shell().info("#{Demo.decorate!(org)} grupos con alias y datos de prueba.")

      {:error, reason} ->
        Mix.raise("Church Metrics respondió: #{inspect(reason)}")
    end
  end

  defp run(org, cm: true) do
    Mix.shell().info("""
    Crearía 100 campus «GP 001 SM 22»… con su service time (jueves 20:00) en la cuenta de
    Church Metrics #{org.cm_email}. No se escribió nada: agrega --yes para ejecutarlo.
    """)
  end

  defp run(org, _opts) do
    %{groups: n, categories_and_roles: roles?} = Demo.seed!(org)

    Mix.shell().info(
      "#{n} grupos locales listos en «#{org.name}»#{if roles?, do: " (con roles)"}."
    )
  end
end
