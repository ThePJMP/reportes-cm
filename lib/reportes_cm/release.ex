defmodule ReportesCm.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  @app :reportes_cm

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc """
  Release-compatible (no Mix) synthetic demo initializer: creates the "Demo Church" organization
  if there is none and loads the 40 New York small groups, history and leader reports (idempotent).
  Refuses unless `DEMO_MODE=true`. An existing organization is only touched when it is
  recognizably the synthetic one: named "Demo Church", no Church Metrics/WAHA settings and only
  "SG NNN" campuses. Missing credentials alone never qualify a database as a demo database.
  """
  def seed_demo do
    unless ReportesCm.Demo.Mode.enabled?(),
      do: raise("refusing to load demo data: set DEMO_MODE=true")

    load_app()
    {:ok, _} = Application.ensure_all_started(@app)

    org =
      case Ash.read!(ReportesCm.Setup.Organization, authorize?: false) do
        [] ->
          ReportesCm.Setup.create_organization!(
            %{name: "Demo Church", timezone: "America/New_York", language: "en", currency: "USD"},
            authorize?: false
          )

        [org] ->
          ensure_synthetic!(org)

        _many ->
          raise "refusing: more than one organization (not a demo database)"
      end

    ReportesCm.Demo.seed!(org, ReportesCm.Demo.size(:demo))
  end

  defp ensure_synthetic!(org) do
    foreign_campus? =
      ReportesCm.Setup.Campus
      |> Ash.read!(authorize?: false)
      |> Enum.any?(&(not String.match?(&1.name, ~r/^SG \d+ /)))

    if org.name != "Demo Church" or org.cm_email not in [nil, ""] or
         org.waha_url not in [nil, ""] or foreign_campus? do
      raise "refusing: this organization is not the synthetic Demo Church (not a demo database)"
    end

    org
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
