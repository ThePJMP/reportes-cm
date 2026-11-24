defmodule ReportesCm.Storage do
  @moduledoc """
  Almacén de archivos (fotos de los reportes). Hoy un volumen local; para pasar a
  RustFS/S3 se escribe otro adaptador con estos dos callbacks y se cambia la config.
  """

  @callback put(key :: String.t(), binary()) :: :ok | {:error, term()}
  @callback get(key :: String.t()) :: {:ok, binary()} | {:error, term()}

  def put(key, data), do: adapter().put(key, data)
  def get(key), do: adapter().get(key)

  defp adapter,
    do: Application.get_env(:reportes_cm, __MODULE__, [])[:adapter] || ReportesCm.Storage.Local
end
