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
  Release-compatible (no Mix) synthetic demo initializer: creates the demo organization if there
  is none and loads the 40 New York small groups, history and leader notes (idempotent).
  Refuses unless `DEMO_MODE=true`, and refuses an organization that has Church Metrics or WAHA
  settings, so it can never touch a real installation.
  """
  def seed_demo do
    unless ReportesCm.Demo.Mode.enabled?(),
      do: raise("refusing to load demo data: set DEMO_MODE=true")

    load_app()
    {:ok, _} = Application.ensure_all_started(@app)

    org =
      case Ash.read!(ReportesCm.Setup.Organization, authorize?: false) do
        [org | _] ->
          org

        [] ->
          ReportesCm.Setup.create_organization!(
            %{name: "Demo Church", timezone: "America/New_York", language: "en", currency: "USD"},
            authorize?: false
          )
      end

    if org.cm_email not in [nil, ""] or org.waha_url not in [nil, ""],
      do:
        raise(
          "refusing: this organization has Church Metrics/WAHA settings (not a demo database)"
        )

    ReportesCm.Demo.seed!(org, ReportesCm.Demo.size(:demo))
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
