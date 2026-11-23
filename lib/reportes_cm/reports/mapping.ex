defmodule ReportesCm.Reports.Mapping do
  @moduledoc "Mapeo de una organización (categorías, roles y campuses), armado desde la BD."

  require Ash.Query

  alias ReportesCm.Setup.{Campus, Category, RoleMapping, ServiceTime}

  defstruct [:timezone, categories: [], roles: [], campuses: []]

  def load(org) do
    categories =
      Category |> for_org(org) |> Ash.Query.filter(active == true) |> Ash.read!(authorize?: false)

    # Las categorías padre solo agrupan (Church Metrics las calcula): no se llenan ni se piden.
    parents = MapSet.new(for c <- categories, c.parent_cm_id, do: c.parent_cm_id)
    categories = Enum.reject(categories, &MapSet.member?(parents, &1.cm_id))

    roles =
      RoleMapping |> for_org(org) |> Ash.Query.load(:category) |> Ash.read!(authorize?: false)

    service_times =
      ServiceTime |> for_org(org) |> Ash.read!(authorize?: false) |> Map.new(&{&1.cm_id, &1})

    %__MODULE__{
      timezone: org.timezone,
      categories: Enum.map(categories, &%{cm_id: &1.cm_id, name: &1.name}),
      roles:
        Enum.map(roles, fn r ->
          %{key: r.key, label: r.label, synonyms: r.synonyms, category_cm_id: r.category.cm_id}
        end),
      campuses:
        for c <-
              Campus
              |> for_org(org)
              |> Ash.Query.filter(active == true)
              |> Ash.read!(authorize?: false) do
          st = service_times[c.service_time_cm_id]

          %{
            cm_id: c.cm_id,
            name: c.name,
            aliases: c.aliases,
            service_time_cm_id: c.service_time_cm_id,
            time_of_day: st && st.time_of_day,
            cm_timezone: (st && st.cm_timezone) || c.cm_timezone
          }
        end
    }
  end

  defp for_org(resource, org), do: Ash.Query.filter(resource, organization_id == ^org.id)
end
