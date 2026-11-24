defmodule ReportesCm.AI.Anthropic do
  @moduledoc """
  Minimal client for Anthropic's Messages API. No retries (Oban does those).

  Key and model come from the DB settings (`Setup.Settings`, set by the admin);
  `opts` and `config :reportes_cm, #{inspect(__MODULE__)}` (`:api_key`, `:model`,
  `:req_options`; e.g. from `ANTHROPIC_*`) take priority: useful in tests and to
  force a value per environment.
  """

  require Logger

  @url "https://api.anthropic.com/v1/messages"
  # El extractor fuerza `tool_choice`; Sonnet 5.5, Opus 5.5 y Fable 5.x lo rechazan (400).
  # Only models verified with forced tool_choice go here.
  @supported_models ~w(claude-sonnet-5 claude-opus-5)
  @default_model "claude-sonnet-5"

  def supported_models, do: @supported_models

  @doc "Configured model (`ANTHROPIC_MODEL` via runtime.exs) or the default."
  def model do
    Application.get_env(:reportes_cm, __MODULE__, [])[:model] || db_setting(:anthropic_model) ||
      @default_model
  end

  @doc "Configured key (environment/config) or the one the admin set; `nil` if none."
  def api_key do
    Application.get_env(:reportes_cm, __MODULE__, [])[:api_key] || db_setting(:anthropic_api_key)
  end

  defp db_setting(field) do
    case ReportesCm.Setup.Settings.current() do
      nil -> nil
      row -> Map.get(row, field)
    end
  end

  @doc "Fails at boot if the environment model is not among the supported ones."
  def validate_config! do
    # Environment model only: the DB is not available yet at boot.
    env_model = Application.get_env(:reportes_cm, __MODULE__, [])[:model] || @default_model

    if env_model not in @supported_models do
      raise ArgumentError,
            "ANTHROPIC_MODEL=#{inspect(env_model)} no está soportado; usa uno de: " <>
              Enum.join(@supported_models, ", ")
    end

    :ok
  end

  @doc "POST /v1/messages. → `{:ok, body}` | `{:error, {:http, status}}` | `{:error, {:permanent, status, msg}}` | `{:error, exception}`."
  def messages(params, opts \\ []) do
    cfg = Keyword.merge(Application.get_env(:reportes_cm, __MODULE__, []), opts)
    # Priority: opts > config/environment (fallback) > DB (set by the admin).
    cfg = Keyword.put_new_lazy(cfg, :api_key, fn -> db_setting(:anthropic_api_key) end)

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
        # The error detail (e.g. a 400 for an invalid schema) is not returned.
        Logger.warning("Anthropic respondió #{status}: #{String.slice(body, 0, 500)}")
        error(status, body)

      {:error, reason} ->
        {:error, reason}
    end
  end

  # 400/401/403 are not fixed by retrying (balance, key, permissions): `{:permanent, status, message}`.
  defp error(status, body) when status in [400, 401, 403] do
    message =
      case Jason.decode(body) do
        {:ok, %{"error" => %{"message" => m}}} when is_binary(m) -> m
        _ -> String.slice(body, 0, 200)
      end

    {:error, {:permanent, status, message}}
  end

  defp error(status, _body), do: {:error, {:http, status}}
end
