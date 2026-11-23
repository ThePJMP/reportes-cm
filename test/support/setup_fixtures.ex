defmodule ReportesCm.SetupFixtures do
  @moduledoc """
  Organizaciones y mapeos en la base de datos para tests.
  """

  alias ReportesCm.ReportFixtures
  alias ReportesCm.Setup

  def organization!(attrs \\ %{}) do
    Setup.create_organization!(
      Map.merge(
        %{
          name: "Red Neftalí",
          timezone: "America/Cancun",
          cm_email: "admin@iglesia.mx",
          cm_api_key: "cm-key",
          waha_url: "http://waha.test",
          waha_api_key: "waha-key",
          waha_session: "neftali-#{System.unique_integer([:positive])}",
          waha_webhook_secret: "webhook-secret",
          report_chat_id: "120363000000000001@g.us"
        },
        attrs
      ),
      authorize?: false
    )
  end

  @doc """
  Organización con el mapeo completo de la Red Neftalí ya guardado
  (campuses, categorías, service times y roles), como si el admin hubiera
  sincronizado y mapeado.
  """
  def red_neftali!(attrs \\ %{}) do
    org = organization!(attrs)
    mapping = ReportFixtures.red_neftali_mapping()

    categories =
      Map.new(mapping.categories, fn c ->
        category =
          Setup.upsert_category!(
            %{
              organization_id: org.id,
              cm_id: c.cm_id,
              name: c.name,
              kind: "Attendance",
              format: "number"
            },
            authorize?: false
          )

        {c.cm_id, category}
      end)

    for c <- mapping.campuses do
      Setup.upsert_service_time!(
        %{
          organization_id: org.id,
          cm_id: c.service_time_cm_id,
          campus_cm_id: c.cm_id,
          day_of_week: 4,
          time_of_day: c.time_of_day,
          cm_timezone: c.cm_timezone
        },
        authorize?: false
      )

      campus =
        Setup.upsert_campus!(
          %{organization_id: org.id, cm_id: c.cm_id, name: c.name, cm_timezone: c.cm_timezone},
          authorize?: false
        )

      Setup.map_campus!(campus, %{aliases: c.aliases, service_time_cm_id: c.service_time_cm_id},
        authorize?: false
      )
    end

    for r <- mapping.roles do
      Setup.create_role_mapping!(
        %{
          organization_id: org.id,
          key: r.key,
          label: r.label,
          synonyms: r.synonyms,
          category_id: Map.fetch!(categories, r.category_cm_id).id
        },
        authorize?: false
      )
    end

    org
  end
end
