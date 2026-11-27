defmodule Mix.Tasks.Reportes.Demo do
  @shortdoc "Creates NYC Small Groups demo data (20 by default, 40 with --demo)"
  @moduledoc """
  Loads demo data into the already configured organization (after the wizard): New York
  Small Groups named «SG 001 Harlem»… with 14 weeks of history, leaders and leader notes.
  Safe to repeat without duplicating. By default 20 groups (quick tests); with `--demo`, all 40.

      mix reportes.demo              # 20 groups, local only, fake ids (doesn't touch Church Metrics)
      mix reportes.demo --demo       # same with all 40 groups
      mix reportes.demo --reset --yes    # deletes this org's LOCAL campuses, reports, leaders and records
      mix reportes.demo --cm         # shows what it would create in the CM account (writes nothing)
      mix reportes.demo --cm --yes   # creates the groups (and missing categories) in CM, syncs, sets aliases
      mix reportes.demo --history --yes  # publishes 14 weeks of numbers and leader notes to CM and syncs them
      mix reportes.demo --notes --yes    # only the leader notes (one per campus and week)

  `--cm --yes` and `--history --yes` write to the organization's Church Metrics account: use
  them only with a demo account. `--reset` never touches CM.
  """
  use Mix.Task

  alias ReportesCm.Demo

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _, _} =
      OptionParser.parse(args,
        strict: [
          cm: :boolean,
          yes: :boolean,
          history: :boolean,
          notes: :boolean,
          demo: :boolean,
          reset: :boolean
        ]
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
      opts[:reset] -> reset(org, opts[:yes])
      opts[:notes] -> notes(org, opts[:yes])
      opts[:history] -> history(org, opts[:yes])
      opts[:cm] -> cm(org, opts[:yes], n)
      true -> local(org, n)
    end
  end

  defp notes(org, true) do
    with {:ok, _} <- ReportesCm.ChurchMetrics.Sync.run(org),
         {:ok, counts} <- Demo.backfill_notes(org) do
      Mix.shell().info("Notes in CM: #{inspect(counts)} (create-only, existing ones untouched).")
      {:ok, n} = ReportesCm.ChurchMetrics.History.sync(org)
      Mix.shell().info("History synced (#{n} records); notes now readable by the assistant.")
    else
      {:error, reason} -> Mix.raise("Church Metrics responded: #{inspect(reason)}")
    end
  end

  defp notes(org, _yes) do
    n = length(Demo.note_bodies(org))

    Mix.shell().info(
      "Would publish up to #{n} notes (one per «SG» campus and week with a leader text) to #{org.cm_email}, " <>
        "only the ones CM does not have yet; existing notes are never touched. Add --yes."
    )
  end

  defp history(org, true) do
    with {:ok, _} <- ReportesCm.ChurchMetrics.Sync.run(org),
         {:ok, n} <- Demo.backfill_history(org),
         {:ok, notes} <- Demo.backfill_notes(org) do
      Mix.shell().info("#{n} records published to CM; notes: #{inspect(notes)}.")
      {:ok, n} = ReportesCm.ChurchMetrics.History.sync(org)
      Mix.shell().info("#{n} records synced: they now show on the map.")
    else
      {:error, reason} -> Mix.raise("Church Metrics responded: #{inspect(reason)}")
    end
  end

  defp history(org, _yes) do
    Mix.shell().info(
      "Would publish 14 weeks × the already-synced «SG» groups × up to 7 categories to #{org.cm_email}. Add --yes."
    )
  end

  defp reset(org, true) do
    %{campuses: n} = Demo.reset_local!(org)
    Mix.shell().info("#{n} local campuses (and their reports, leaders and records) deleted.")
  end

  defp reset(org, _yes) do
    Mix.shell().info(
      "Would delete every local campus, service time, report, leader and CM record of «#{org.name}». Add --yes."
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
    Would create #{n} campuses «SG 001 Harlem»… with their service time (Thursday 20:00) in the
    Church Metrics account #{org.cm_email}. Nothing was written: add --yes to run it.
    """)
  end

  defp local(org, n) do
    %{groups: groups, categories_and_roles: roles?, reports: r} = Demo.seed!(org, n)

    Mix.shell().info(
      "#{groups} local groups ready in «#{org.name}»#{if roles?, do: " (with roles)"}: " <>
        "#{r.leaders} leaders, #{r.reports} reports, #{r.records} report records."
    )
  end
end
