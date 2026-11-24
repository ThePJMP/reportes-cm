defmodule Mix.Tasks.Reportes.Demo do
  @shortdoc "Crea grupos pequeños de prueba en Cancún (5 por defecto, 100 con --demo)"
  @moduledoc """
  Carga datos de prueba en la organización ya configurada (después del asistente):
  grupos pequeños en Cancún con alias «GP 001»… Se puede repetir sin duplicar.
  Por defecto son 5 (pruebas rápidas, pocos tokens); con `--demo` son los 100 del demo final.

      mix reportes.demo              # 5 grupos, solo local, ids ficticios (no toca Church Metrics)
      mix reportes.demo --demo       # lo mismo con los 100 grupos
      mix reportes.demo --cm         # muestra qué crearía en la cuenta de CM (no escribe)
      mix reportes.demo --cm --yes   # crea los grupos en CM, sincroniza y les pone alias
      mix reportes.demo --history --yes  # publica 8 semanas de asistencia en CM y las sincroniza

  Con `--cm --yes` se escribe en la cuenta de Church Metrics de la organización: úsalo
  solo con una cuenta demo.
  """
  use Mix.Task

  alias ReportesCm.Demo

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _, _} =
      OptionParser.parse(args,
        strict: [cm: :boolean, yes: :boolean, history: :boolean, demo: :boolean]
      )

    case Ash.read!(ReportesCm.Setup.Organization, authorize?: false) do
      [org | _] ->
        {demo?, opts} = Keyword.pop(opts, :demo, false)
        run(org, opts, Demo.size(if(demo?, do: :demo, else: :test)))

      [] ->
        Mix.raise("Aún no hay organización: completa el asistente en /admin/onboarding.")
    end
  end

  defp run(org, opts, n) do
    cond do
      opts[:history] -> history(org, opts[:yes])
      opts[:cm] -> cm(org, opts[:yes], n)
      true -> local(org, n)
    end
  end

  defp history(org, true) do
    with {:ok, _} <- ReportesCm.ChurchMetrics.Sync.run(org),
         {:ok, n} <- Demo.backfill_history(org) do
      Mix.shell().info("#{n} registros publicados en CM (#{org.cm_email}).")
      {:ok, n} = ReportesCm.ChurchMetrics.History.sync(org)
      Mix.shell().info("#{n} registros sincronizados: ya se ven en el mapa.")
    else
      {:error, reason} -> Mix.raise("Church Metrics respondió: #{inspect(reason)}")
    end
  end

  defp history(org, _yes) do
    Mix.shell().info(
      "Publicaría ~8 semanas × los grupos «GP» ya sincronizados × hasta 4 categorías en #{org.cm_email}. Agrega --yes."
    )
  end

  defp cm(org, true, n) do
    creds = %{email: org.cm_email, api_key: org.cm_api_key}

    case Demo.create_in_cm(creds, n) do
      {:ok, %{created: created, existing: existing}} ->
        Mix.shell().info(
          "En CM (#{org.cm_email}): #{created} grupos creados, #{existing} ya estaban."
        )

        {:ok, _} = ReportesCm.ChurchMetrics.Sync.run(org)
        Mix.shell().info("#{Demo.decorate!(org, n)} grupos con alias y datos de prueba.")

      {:error, reason} ->
        Mix.raise("Church Metrics respondió: #{inspect(reason)}")
    end
  end

  defp cm(org, _yes, n) do
    Mix.shell().info("""
    Crearía #{n} campus «GP 001 SM 22»… con su service time (jueves 20:00) en la cuenta de
    Church Metrics #{org.cm_email}. No se escribió nada: agrega --yes para ejecutarlo.
    """)
  end

  defp local(org, n) do
    %{groups: groups, categories_and_roles: roles?} = Demo.seed!(org, n)

    Mix.shell().info(
      "#{groups} grupos locales listos en «#{org.name}»#{if roles?, do: " (con roles)"}."
    )
  end
end
