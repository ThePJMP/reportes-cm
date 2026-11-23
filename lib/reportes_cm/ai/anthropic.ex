defmodule ReportesCm.AI.Anthropic do
  @moduledoc """
  Cliente mínimo de la API de mensajes de Anthropic. Sin reintentos (los hace Oban).

  Opciones (`opts` o `config :reportes_cm, #{inspect(__MODULE__)}`): `:api_key`
  (config de la instalación, de `ANTHROPIC_API_KEY` en runtime.exs), `:model` y
  `:req_options`.
  """

  require Logger

  @url "https://api.anthropic.com/v1/messages"
  # El extractor fuerza `tool_choice`; Sonnet 5.5, Opus 5.5 y Fable 5.x lo rechazan (400).
  # Solo van aquí modelos verificados con tool_choice forzado.
  @supported_models ~w(claude-sonnet-5 claude-opus-5)
  @default_model "claude-sonnet-5"

  def supported_models, do: @supported_models

  @doc "Modelo configurado (`ANTHROPIC_MODEL` vía runtime.exs) o el default."
  def model, do: Application.get_env(:reportes_cm, __MODULE__, [])[:model] || @default_model

  @doc "Falla al arrancar si el modelo configurado no está entre los soportados."
  def validate_config! do
    if model() not in @supported_models do
      raise ArgumentError,
            "ANTHROPIC_MODEL=#{inspect(model())} no está soportado; usa uno de: " <>
              Enum.join(@supported_models, ", ")
    end

    :ok
  end

  @doc "POST /v1/messages. → `{:ok, body}` | `{:error, {:http, status}}` | `{:error, exception}`."
  def messages(params, opts \\ []) do
    cfg = Keyword.merge(Application.get_env(:reportes_cm, __MODULE__, []), opts)

    req_opts =
      [
        method: :post,
        url: @url,
        headers: [
          {"x-api-key", cfg[:api_key]},
          {"anthropic-version", "2023-06-01"}
        ],
        json: Map.put_new(params, :model, cfg[:model] || model()),
        retry: false,
        # Los errores pueden venir en texto plano.
        decode_body: false
      ] ++ (cfg[:req_options] || [])

    if is_nil(cfg[:api_key]),
      do: {:error, :missing_api_key},
      else: request(req_opts)
  end

  defp request(req_opts) do
    case Req.request(req_opts) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        Jason.decode(body)

      {:ok, %{status: status, body: body}} ->
        # El detalle del error (p. ej. un 400 por esquema inválido) no viaja en el retorno.
        Logger.warning("Anthropic respondió #{status}: #{String.slice(body, 0, 500)}")
        {:error, {:http, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
