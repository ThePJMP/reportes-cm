defmodule ReportesCm.Storage.Local do
  @moduledoc "Adaptador de `ReportesCm.Storage` sobre un directorio (`config :reportes_cm, ReportesCm.Storage, root: ...`)."
  @behaviour ReportesCm.Storage

  @impl true
  def put(key, data) do
    with {:ok, path} <- path(key),
         :ok <- File.mkdir_p(Path.dirname(path)) do
      File.write(path, data)
    end
  end

  @impl true
  def get(key) do
    with {:ok, path} <- path(key), do: File.read(path)
  end

  # Las llaves las genera el sistema, pero nunca se confía: sin «..» ni rutas absolutas.
  defp path(key) do
    if Path.safe_relative(key) == :error,
      do: {:error, :invalid_key},
      else: {:ok, Path.join(root(), key)}
  end

  defp root,
    do: Application.get_env(:reportes_cm, ReportesCm.Storage, [])[:root] || "priv/storage"
end
