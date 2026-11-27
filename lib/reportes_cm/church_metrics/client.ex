defmodule ReportesCm.ChurchMetrics.Client do
  @moduledoc """
  Church Metrics API client. No retries: retries belong to Oban.

  `creds` = `%{email:, api_key:}`.
  """

  @base "https://churchmetrics.com/api/v1/"
  @resources %{
    campuses: "campuses.json",
    categories: "categories.json",
    service_times: "service_times.json"
  }

  @doc "Full list of a resource, following `Link rel=\"next\"`."
  def list(creds, resource) when is_map_key(@resources, resource) do
    # High per_page: with pages of 31, CM repeats rows across pages (103 of 100 in service_times).
    url = @base <> Map.fetch!(@resources, resource) <> "?per_page=200"

    with {:ok, rows} <- fetch_pages(creds, url, []), do: {:ok, Enum.uniq_by(rows, & &1["id"])}
  end

  @doc """
  Records of a CM `week_reference` (7-day week anchored on CM's epoch).
  Without a filter the API returns everything since 2021, hence one week at a time.
  """
  def list_records(creds, week_reference) when is_integer(week_reference) do
    url = @base <> "records.json?per_page=200&week_reference=#{week_reference}"
    with {:ok, rows} <- fetch_pages(creds, url, []), do: {:ok, Enum.uniq_by(rows, & &1["id"])}
  end

  @doc "Notes of a CM `week_reference` (one per campus and service time)."
  def list_notes(creds, week_reference) when is_integer(week_reference) do
    url = @base <> "notes.json?per_page=200&week_reference=#{week_reference}"
    with {:ok, rows} <- fetch_pages(creds, url, []), do: {:ok, Enum.uniq_by(rows, & &1["id"])}
  end

  def create_record(creds, record) when is_map(record) do
    creds |> request(method: :post, url: @base <> "records.json", json: record) |> handle()
  end

  @doc "One note per campus and time: a second POST gives 422 with the id of the existing one."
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

  @doc "Creates a campus, service time or category (`POST /campuses.json`, `/service_times.json`, `/categories.json`)."
  def create(creds, resource, body)
      when resource in [:campuses, :service_times, :categories] and is_map(body) do
    creds
    |> request(method: :post, url: @base <> Map.fetch!(@resources, resource), json: body)
    |> handle()
  end

  @doc "Edits a campus or service time (`PUT /campuses/ID.json`)."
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

  # Only a `next` on the same host is followed, so credentials are not sent elsewhere.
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
      # Errors (401/403/5xx) may come as plain text: decode by hand.
      decode_body: false
    ]
    |> Keyword.merge(opts)
    |> Keyword.merge(Application.get_env(:reportes_cm, __MODULE__, [])[:req_options] || [])
    |> ReportesCm.Demo.Mode.request()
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
