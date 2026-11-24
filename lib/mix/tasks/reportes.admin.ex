defmodule Mix.Tasks.Reportes.Admin do
  @shortdoc "Crea o promueve un administrador del sistema"
  @moduledoc """
  Crea (o promueve) un administrador. La contraseña va en `ADMIN_PASSWORD` para que
  no quede en el historial del shell.

      ADMIN_PASSWORD=... mix reportes.admin correo@dominio.com
  """
  use Mix.Task

  @impl Mix.Task
  def run([email]) do
    Mix.Task.run("app.start")

    password =
      System.get_env("ADMIN_PASSWORD") || Mix.raise("Define ADMIN_PASSWORD (mínimo 8 caracteres)")

    ReportesCm.Accounts.ensure_admin!(email, password)
    Mix.shell().info("Administrador listo: #{email}")
  end

  def run(_), do: Mix.raise("Uso: ADMIN_PASSWORD=... mix reportes.admin correo@dominio.com")
end
