defmodule ReportesCm.ChurchMetrics.Sync do
  @moduledoc """
  Local copy of an organization's campuses, categories and service times.

  Everything is read from the API first; only if all three reads succeed is anything written
  (in one transaction). What no longer comes back becomes `active: false`, not deleted.
  """
  require Ash.Query

  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Repo
  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Campus, Category, ServiceTime}

  def run(org) do
    org = Ash.load!(org, [:cm_api_key], authorize?: false)
    creds = %{email: org.cm_email, api_key: org.cm_api_key}

    with {:ok, campuses} <- Client.list(creds, :campuses),
         {:ok, categories} <- Client.list(creds, :categories),
         {:ok, service_times} <- Client.list(creds, :service_times) do
      Repo.transaction(fn ->
        upsert(Category, org, categories, &category_attrs/1)
        upsert(ServiceTime, org, service_times, &service_time_attrs/1)
        upsert(Campus, org, campuses, &campus_attrs/1)
        default_service_times(org)

        %{
          campuses: length(campuses),
          categories: length(categories),
          service_times: length(service_times)
        }
      end)
    end
  end

  defp upsert(resource, org, items, attrs_fun) do
    inputs = Enum.map(items, &Map.put(attrs_fun.(&1), :organization_id, org.id))
    seen = Enum.map(inputs, & &1.cm_id)

    Ash.bulk_create!(inputs, resource, :upsert, authorize?: false, return_errors?: true)

    resource
    |> Ash.Query.filter(organization_id == ^org.id and active and cm_id not in ^seen)
    |> Ash.bulk_update!(:deactivate, %{}, authorize?: false, strategy: :atomic)
  end

  defp category_attrs(c),
    do: %{
      cm_id: c["id"],
      name: c["name"],
      kind: c["kind"],
      format: c["format"],
      parent_cm_id: c["parent_id"]
    }

  defp campus_attrs(c) do
    %{
      cm_id: c["id"],
      name: first_present([c["description"], c["slug"]]),
      cm_timezone: c["timezone"],
      active: Map.get(c, "active", true)
    }
  end

  # The API sends `description: ""` (not nil) for real campuses: the useful name is the slug.
  defp first_present(values), do: Enum.find(values, &(is_binary(&1) and String.trim(&1) != ""))

  defp service_time_attrs(st) do
    %{
      cm_id: st["id"],
      campus_cm_id: get_in(st, ["campus", "id"]),
      day_of_week: st["day_of_week"],
      time_of_day: time_of_day(st["time_of_day"]),
      cm_timezone: st["timezone"]
    }
  end

  # The API sends the time as a datetime with a filler date: "2000-01-01T20:00:00Z".
  defp time_of_day(nil), do: nil

  defp time_of_day(iso) do
    {:ok, dt, _} = DateTime.from_iso8601(iso)
    dt |> DateTime.to_time() |> Time.to_iso8601()
  end

  # A campus with a single service time takes it as default (if it has none yet).
  defp default_service_times(org) do
    by_campus =
      ServiceTime
      |> Ash.Query.filter(organization_id == ^org.id and active)
      |> Ash.read!(authorize?: false)
      |> Enum.group_by(& &1.campus_cm_id)

    Campus
    |> Ash.Query.filter(organization_id == ^org.id and is_nil(service_time_cm_id))
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn campus ->
      with [only] <- Map.get(by_campus, campus.cm_id, []) do
        Setup.map_campus!(campus, %{service_time_cm_id: only.cm_id}, authorize?: false)
      end
    end)
  end
end
