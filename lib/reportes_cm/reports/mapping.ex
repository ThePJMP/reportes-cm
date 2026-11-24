defmodule ReportesCm.Reports.Mapping do
  @moduledoc "An organization's mapping (categories, roles and campuses), built from the DB."

  require Ash.Query

  alias ReportesCm.Setup.{Campus, Category, ServiceTime}

  defstruct [:timezone, categories: [], roles: [], campuses: []]

  def load(org) do
    categories =
      Category |> for_org(org) |> Ash.Query.filter(active == true) |> Ash.read!(authorize?: false)

    # Parent categories only group (Church Metrics computes them): they are neither filled nor asked for.
    categories = Category.leaves(categories)

    service_times =
      ServiceTime |> for_org(org) |> Ash.read!(authorize?: false) |> Map.new(&{&1.cm_id, &1})

    %__MODULE__{
      timezone: org.timezone,
      categories: Enum.map(categories, &%{cm_id: &1.cm_id, name: &1.name}),
      # What the leader writes resolves directly to a category (key "c<cm_id>");
      # money is not reported over WhatsApp.
      roles:
        for c <- categories, c.format != "currency" do
          %{
            key: category_key(c.cm_id),
            label: c.name,
            synonyms: c.synonyms,
            category_cm_id: c.cm_id
          }
        end,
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

  @doc "Key Claude and the suggestions use to identify a category."
  def category_key(cm_id), do: "c#{cm_id}"

  defp for_org(resource, org), do: Ash.Query.filter(resource, organization_id == ^org.id)
end
