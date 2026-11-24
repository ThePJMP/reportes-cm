defmodule ReportesCm.Storage do
  @moduledoc """
  File store (report photos). Currently a local volume; to move to
  RustFS/S3, write another adapter with these two callbacks and change the config.
  """

  @callback put(key :: String.t(), binary()) :: :ok | {:error, term()}
  @callback get(key :: String.t()) :: {:ok, binary()} | {:error, term()}

  def put(key, data), do: adapter().put(key, data)
  def get(key), do: adapter().get(key)

  defp adapter,
    do: Application.get_env(:reportes_cm, __MODULE__, [])[:adapter] || ReportesCm.Storage.Local
end
