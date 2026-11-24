defmodule ReportesCm.ChurchMetrics.Campuses do
  @moduledoc """
  Creating and deactivating campuses from this system, pushing them to Church Metrics. CM remains
  the source of name and status: what changes there arrives with the
  sync; here we only create new campuses and deactivate them.
  """
  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Setup

  @doc """
  Creates the campus and its service time in CM and stores them here.
  `attrs`: `name`, `day_of_week` (0 = Sunday), `time_of_day` ("20:00") and `timezone`.

  If CM creates the campus but the service time fails, the campus is still saved and
  `{:error, {:service_time, campus, reason}}` is returned (otherwise it would be invisible here).
  """
  def create(org, attrs) do
    with {:ok, name, day, time, tz} <- validate(attrs),
         creds = creds(org),
         {:ok, %{"id" => cm_id}} <-
           Client.create(creds, :campuses, %{
             slug: slug(name),
             description: name,
             timezone: tz,
             active: true
           }) do
      campus =
        Setup.upsert_campus!(
          %{organization_id: org.id, cm_id: cm_id, name: name, cm_timezone: tz},
          authorize?: false
        )

      service_time(org, creds, campus, day, time, tz)
    end
  end

  @doc "Deactivates the campus in CM and here."
  def deactivate(org, campus) do
    with {:ok, _} <- Client.update(creds(org), :campuses, campus.cm_id, %{active: false}) do
      {:ok, Ash.update!(campus, %{}, action: :deactivate, authorize?: false)}
    end
  end

  @doc "CM only accepts 'Current' on Sunday; Thursday to Saturday count toward the following Sunday."
  def relation_to_sunday(0), do: "Current"
  def relation_to_sunday(day) when day in 1..3, do: "After"
  def relation_to_sunday(_day), do: "Before"

  defp service_time(org, creds, campus, day, time, tz) do
    body = %{
      campus_id: campus.cm_id,
      day_of_week: day,
      time_of_day: "2000-01-01T#{Time.to_iso8601(time)}Z",
      timezone: tz,
      relation_to_sunday: relation_to_sunday(day)
    }

    case Client.create(creds, :service_times, body) do
      {:ok, %{"id" => st_id}} ->
        Setup.upsert_service_time!(
          %{
            organization_id: org.id,
            cm_id: st_id,
            campus_cm_id: campus.cm_id,
            day_of_week: day,
            time_of_day: Time.to_iso8601(time),
            cm_timezone: tz
          },
          authorize?: false
        )

        {:ok, Setup.map_campus!(campus, %{service_time_cm_id: st_id}, authorize?: false)}

      {:error, reason} ->
        {:error, {:service_time, campus, reason}}
    end
  end

  defp validate(%{name: name, day_of_week: day, time_of_day: time, timezone: tz}) do
    name = String.trim(name || "")

    with true <- name != "" and String.length(name) <= 80,
         true <- is_integer(day) and day in 0..6,
         {:ok, time} <- Time.from_iso8601((time || "") <> ":00"),
         true <- is_binary(tz) and tz != "" do
      {:ok, name, day, time, tz}
    else
      _ -> {:error, :invalid}
    end
  end

  defp validate(_), do: {:error, :invalid}

  # The slug is CM's short code: "GP 042 SM 22" → "GP042SM22".
  defp slug(name),
    do: name |> String.upcase() |> String.replace(~r/[^A-Z0-9]/u, "") |> String.slice(0, 20)

  defp creds(org) do
    org = Ash.load!(org, [:cm_api_key], authorize?: false)
    %{email: org.cm_email, api_key: org.cm_api_key}
  end
end
