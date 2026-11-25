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

  def campus!(org, attrs) do
    Setup.upsert_campus!(
      Map.merge(%{organization_id: org.id, cm_timezone: "America/Cancun"}, attrs),
      authorize?: false
    )
  end

  @doc "A category the admin has marked as counting toward a meeting's total."
  def counted_category!(org, attrs \\ %{}) do
    org
    |> category!(Map.merge(%{metric: :total}, attrs))
  end

  def category!(org, attrs) do
    cat =
      Setup.upsert_category!(
        Map.merge(
          %{
            organization_id: org.id,
            cm_id: System.unique_integer([:positive]),
            name: "Cat",
            format: "number"
          },
          Map.drop(attrs, [:metric])
        ),
        authorize?: false
      )

    if attrs[:metric],
      do: Setup.classify_category!(cat, %{metric: attrs.metric}, authorize?: false),
      else: cat
  end

  @doc """
  Organización con el mapeo completo de la Red Neftalí ya guardado
  (campuses, categorías con sinónimos y service times), como si el admin hubiera
  sincronizado y mapeado.
  """
  def red_neftali!(attrs \\ %{}) do
    org = organization!(attrs)
    mapping = ReportFixtures.red_neftali_mapping()

    for c <- mapping.categories do
      Setup.upsert_category!(
        %{
          organization_id: org.id,
          cm_id: c.cm_id,
          name: c.name,
          kind: "Attendance",
          format: "number",
          synonyms:
            for(
              r <- mapping.roles,
              r.category_cm_id == c.cm_id,
              n <- [r.key, r.label | r.synonyms],
              do: n
            )
        },
        authorize?: false
      )
    end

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

    org
  end
end
