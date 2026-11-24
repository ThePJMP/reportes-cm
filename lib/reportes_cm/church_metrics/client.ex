defmodule ReportesCm.ChurchMetrics.Client do
  @moduledoc """
  Cliente de la API de Church Metrics. Sin reintentos: los reintentos son de Oban.

  `creds` = `%{email:, api_key:}`.
  """

  @base "https://churchmetrics.com/api/v1/"
  @resources %{
    campuses: "campuses.json",
    categories: "categories.json",
    service_times: "service_times.json"
  }

  @doc "Lista completa de un recurso, siguiendo `Link rel=\"next\"`."
  def list(creds, resource) when is_map_key(@resources, resource) do
    # per_page alto: con páginas de 31, CM repite filas entre páginas (103 de 100 en service_times).
    url = @base <> Map.fetch!(@resources, resource) <> "?per_page=200"

    with {:ok, rows} <- fetch_pages(creds, url, []), do: {:ok, Enum.uniq_by(rows, & &1["id"])}
  end

  @doc """
  Registros de una `week_reference` de CM (semana de 7 días anclada en la época de CM).
  Sin filtro la API devuelve todo desde 2021, por eso se pide semana por semana.
  """
  def list_records(creds, week_reference) when is_integer(week_reference) do
    url = @base <> "records.json?per_page=200&week_reference=#{week_reference}"
    with {:ok, rows} <- fetch_pages(creds, url, []), do: {:ok, Enum.uniq_by(rows, & &1["id"])}
  end

  def create_record(creds, record) when is_map(record) do
    creds |> request(method: :post, url: @base <> "records.json", json: record) |> handle()
  end

  @doc "Una nota por campus y horario: un segundo POST da 422 con el id de la existente."
  def create_note(creds, note) when is_map(note) do
    creds |> request(method: :post, url: @base <> "notes.json", json: note) |> handle()
  end

  def get_note(creds, id) when is_integer(id) do
    creds |> request(method: :get, url: @base <> "notes/#{id}.json") |> handle()
  end

  def update_note(creds, id, text) when is_integer(id) and is_binary(text) do
    creds
    |> request(method: :put, url: @base <> "notes/#{id}.json", json: %{text: text})
    |> handle()
  end

  @doc "Crea un campus o un service time (`POST /campuses.json`, `/service_times.json`)."
  def create(creds, resource, body)
      when resource in [:campuses, :service_times] and is_map(body) do
    creds
    |> request(method: :post, url: @base <> Map.fetch!(@resources, resource), json: body)
    |> handle()
  end

  @doc "Edita un campus o service time (`PUT /campuses/ID.json`)."
  def update(creds, resource, id, body)
      when resource in [:campuses, :service_times] and is_integer(id) and is_map(body) do
    path = String.replace_suffix(Map.fetch!(@resources, resource), ".json", "/#{id}.json")
    creds |> request(method: :put, url: @base <> path, json: body) |> handle()
  end

  defp fetch_pages(_creds, nil, acc), do: {:ok, acc}

  defp fetch_pages(creds, url, acc) do
    resp = request(creds, method: :get, url: url)

    case handle(resp) do
      {:ok, body} when is_list(body) ->
        fetch_pages(creds, next_url(resp), acc ++ body)

      {:ok, other} ->
        {:error, {:unexpected_body, other}}

      error ->
        error
    end
  end

  # Solo se sigue un `next` del mismo host, para no mandar las credenciales a otro lado.
  defp next_url({:ok, resp}) do
    with [link | _] <- Req.Response.get_header(resp, "link"),
         [_, url] <- Regex.run(~r/<([^>]+)>\s*;\s*rel=["']next["']/, link),
         %URI{host: "churchmetrics.com"} <- URI.parse(url) do
      url
    else
      _ -> nil
    end
  end

  defp request(creds, opts) do
    [
      headers: [{"x-auth-user", creds.email}, {"x-auth-key", creds.api_key}],
      retry: false,
      # Los errores (401/403/5xx) pueden venir en texto plano: se decodifica a mano.
      decode_body: false
    ]
    |> Keyword.merge(opts)
    |> Keyword.merge(Application.get_env(:reportes_cm, __MODULE__, [])[:req_options] || [])
    |> Req.request()
  end

  defp handle({:ok, %{status: status, body: body}}) when status in 200..299,
    do: {:ok, decode(body)}

  defp handle({:ok, %{status: 401}}), do: {:error, :unauthorized}
  defp handle({:ok, %{status: 403}}), do: {:error, :rate_limited}
  defp handle({:ok, %{status: status, body: body}}), do: {:error, {:http, status, decode(body)}}
  defp handle({:error, reason}), do: {:error, reason}

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, json} -> json
      {:error, _} -> body
    end
  end
end
