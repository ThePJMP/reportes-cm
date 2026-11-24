defmodule ReportesCm.Reports.Notes do
  @moduledoc """
  Publica en Church Metrics la nota del reporte (una por campus y horario).
  Se limpia de teléfonos y correos y se recorta; si ya hay una nota ese día se le añade.
  Un fallo se devuelve, nunca bloquea el reporte.
  """
  alias ReportesCm.ChurchMetrics.Client

  @max 500

  @doc "Sin teléfonos ni correos, recortada. `nil` si queda vacía."
  def clean(text) do
    text
    |> String.replace(~r/[\w.+-]+@[\w-]+\.[\w.-]+/, "…")
    |> String.replace(~r/\+?\d[\d\s-]{6,}\d/, "…")
    |> String.trim()
    |> String.slice(0, @max)
    |> case do
      "" -> nil
      clean -> clean
    end
  end

  @doc "`campus` trae `cm_id`, `service_time_cm_id`, `time_of_day` y `cm_timezone`."
  def publish(creds, campus, date, text) do
    with text when is_binary(text) <- clean(text),
         note = %{
           campus_id: campus.cm_id,
           service_time_id: campus.service_time_cm_id,
           service_date_time: "#{date}T#{campus.time_of_day}Z",
           service_timezone: campus.cm_timezone,
           text: text
         } do
      case Client.create_note(creds, note) do
        {:ok, _} -> :ok
        {:error, {:http, 422, body}} -> append(creds, existing_id(body), text)
        error -> error
      end
    else
      nil -> :ok
    end
  end

  defp existing_id(body) do
    with [msg | _] <- get_in(body, ["errors", "base"]) |> List.wrap(),
         [_, id] <- Regex.run(~r/with id (\d+)/, msg) do
      String.to_integer(id)
    else
      _ -> nil
    end
  end

  defp append(_creds, nil, _text), do: {:error, :note_conflict}

  defp append(creds, id, text) do
    with {:ok, %{"text" => current}} <- Client.get_note(creds, id) do
      current = current || ""

      if String.contains?(current, text),
        do: :ok,
        else: with({:ok, _} <- Client.update_note(creds, id, current <> "\n" <> text), do: :ok)
    end
  end
end
