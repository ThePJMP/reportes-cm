defmodule ReportesCm.AI.Anthropic do
  @moduledoc """
  Cliente mínimo de la API de mensajes de Anthropic. Sin reintentos (los hace Oban).

  Opciones (`opts` o `config :reportes_cm, #{inspect(__MODULE__)}`): `:api_key`
  (si falta, `ANTHROPIC_API_KEY`), `:model` y `:req_options`.
  """

  require Logger

  @url "https://api.anthropic.com/v1/messages"
  # Sonnet 5.5 / Opus 5.5 / Fable 5.x rechazan tool_choice forzado (400); Sonnet 5 lo admite.
  @default_model "claude-sonnet-5"

  @doc "POST /v1/messages. → `{:ok, body}` | `{:error, {:http, status}}` | `{:error, exception}`."
  def messages(params, opts \\ []) do
    cfg = Keyword.merge(Application.get_env(:reportes_cm, __MODULE__, []), opts)

    req_opts =
      [
        method: :post,
        url: @url,
        headers: [
          {"x-api-key", cfg[:api_key] || System.fetch_env!("ANTHROPIC_API_KEY")},
          {"anthropic-version", "2023-06-01"}
        ],
        json: Map.put_new(params, :model, cfg[:model] || @default_model),
        retry: false,
        # Los errores pueden venir en texto plano.
        decode_body: false
      ] ++ (cfg[:req_options] || [])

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
