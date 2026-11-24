defmodule Mix.Tasks.Reportes.Demo do
  @shortdoc "Creates small test groups in Cancún (5 by default, 100 with --demo)"
  @moduledoc """
  Loads test data into the already configured organization (after the wizard):
  small groups in Cancún with aliases «GP 001»… Safe to repeat without duplicating.
  By default 5 (quick tests, few tokens); with `--demo` the 100 of the final demo.

      mix reportes.demo              # 5 groups, local only, fake ids (doesn't touch Church Metrics)
      mix reportes.demo --demo       # same with all 100 groups
      mix reportes.demo --cm         # shows what it would create in the CM account (writes nothing)
      mix reportes.demo --cm --yes   # creates the groups in CM, syncs and sets their aliases
      mix reportes.demo --history --yes  # publishes 8 weeks of attendance to CM and syncs them

  `--cm --yes` writes to the organization's Church Metrics account: use it
  only with a demo account.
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
        Mix.raise("No organization yet: complete the wizard at /admin/onboarding.")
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
      Mix.shell().info("#{n} records published to CM (#{org.cm_email}).")
      {:ok, n} = ReportesCm.ChurchMetrics.History.sync(org)
      Mix.shell().info("#{n} records synced: they now show on the map.")
    else
      {:error, reason} -> Mix.raise("Church Metrics responded: #{inspect(reason)}")
    end
  end

  defp history(org, _yes) do
    Mix.shell().info(
      "Would publish ~8 weeks × the already-synced «GP» groups × up to 4 categories to #{org.cm_email}. Add --yes."
    )
  end

  defp cm(org, true, n) do
    creds = %{email: org.cm_email, api_key: org.cm_api_key}

    case Demo.create_in_cm(creds, n) do
      {:ok, %{created: created, existing: existing}} ->
        Mix.shell().info(
          "In CM (#{org.cm_email}): #{created} groups created, #{existing} already existed."
        )

        {:ok, _} = ReportesCm.ChurchMetrics.Sync.run(org)
        Mix.shell().info("#{Demo.decorate!(org, n)} groups with aliases and test data.")

      {:error, reason} ->
        Mix.raise("Church Metrics responded: #{inspect(reason)}")
    end
  end

  defp cm(org, _yes, n) do
    Mix.shell().info("""
    Would create #{n} campuses «GP 001 SM 22»… with their service time (Thursday 20:00) in the
    Church Metrics account #{org.cm_email}. Nothing was written: add --yes to run it.
    """)
  end

  defp local(org, n) do
    %{groups: groups, categories_and_roles: roles?} = Demo.seed!(org, n)

    Mix.shell().info(
      "#{groups} local groups ready in «#{org.name}»#{if roles?, do: " (with roles)"}."
    )
  end
end
