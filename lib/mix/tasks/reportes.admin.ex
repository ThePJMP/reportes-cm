defmodule Mix.Tasks.Reportes.Admin do
  @shortdoc "Creates or promotes a system administrator"
  @moduledoc """
  Creates (or promotes) an administrator. The password goes in `ADMIN_PASSWORD` so
  it doesn't end up in the shell history.

      ADMIN_PASSWORD=... mix reportes.admin email@example.com
  """
  use Mix.Task

  @impl Mix.Task
  def run([email]) do
    Mix.Task.run("app.start")

    password =
      System.get_env("ADMIN_PASSWORD") || Mix.raise("Set ADMIN_PASSWORD (minimum 8 characters)")

    ReportesCm.Accounts.ensure_admin!(email, password)
    Mix.shell().info("Administrator ready: #{email}")
  end

  def run(_), do: Mix.raise("Uso: ADMIN_PASSWORD=... mix reportes.admin email@example.com")
end
