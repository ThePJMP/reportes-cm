defmodule ReportesCm.Demo do
  @moduledoc """
  Datos de prueba: 100 grupos pequeños repartidos por Cancún (campus con alias
  «GP 001», dirección, anfitrión y coordenadas aproximadas) y, si la organización
  aún no tiene, categorías y roles de ejemplo. Idempotente: se puede correr de nuevo.

  `seed!/1` usa ids de Church Metrics ficticios (rango 900 000+): sirve para probar el bot
  sin tocar CM. Para publicar de verdad en una cuenta demo: `create_in_cm/1`, sincronizar y
  `decorate!/1`.
  """
  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Campus, Category, RoleMapping}

  require Ash.Query

  @groups 100
  @first_campus 900_001
  @first_service_time 800_001
  @timezone "America/Cancun"
  # Zona de Church Metrics con la hora de Cancún (la que ya usan los campus reales).
  @cm_timezone "Bogota"

  # {zona, latitud, longitud, código postal}: 20 zonas, 5 grupos en cada una.
  @zones [
    {"Puerto Juárez", 21.1920, -86.8090, "77500"},
    {"SM 22", 21.1635, -86.8270, "77500"},
    {"SM 23", 21.1590, -86.8300, "77500"},
    {"SM 24", 21.1580, -86.8240, "77500"},
    {"SM 27", 21.1670, -86.8300, "77500"},
    {"SM 29", 21.1700, -86.8340, "77509"},
    {"SM 50", 21.1550, -86.8330, "77507"},
    {"Región 91", 21.1735, -86.8570, "77536"},
    {"Región 94", 21.1690, -86.8510, "77518"},
    {"Región 100", 21.1370, -86.8790, "77535"},
    {"Región 102", 21.1490, -86.8890, "77535"},
    {"Región 233", 21.1180, -86.8700, "77560"},
    {"Región 235", 21.1170, -86.8800, "77560"},
    {"Villas Otoch", 21.1490, -86.8640, "77536"},
    {"Paraíso Maya", 21.1780, -86.8800, "77536"},
    {"Prado Norte", 21.1900, -86.8300, "77519"},
    {"Colosio", 21.1430, -86.8700, "77535"},
    {"Tierra Maya", 21.1380, -86.8950, "77539"},
    {"Cumbres", 21.1500, -86.8300, "77560"},
    {"Bonfil", 21.0950, -86.8760, "77560"}
  ]

  @first_names ~w(María José Luis Ana Carlos Laura Miguel Sofía Jorge Daniela Pedro Karla Raúl Fernanda Andrés Paola Héctor Lucía Iván Elena)
  @last_names ~w(Canul Pech Chan Euán May Tun Poot Balam Cauich Dzul Herrera Gómez Ramírez Castillo Sosa Medina Aguilar Cruz Ortega Navarro)

  @categories [
    {9001, "Supervisores"},
    {9002, "Líderes"},
    {9003, "Jóvenes"},
    {9004, "Invitados"}
  ]

  @roles [
    {"supervisor", "Supervisor", ["supervisora", "sup"], 9001},
    {"pastor", "Pastor", ["pastora"], 9001},
    {"lider", "Líder", ["lider", "líderes", "lideres"], 9002},
    {"sublider", "Sublíder", ["sub líder", "sub-líder", "sublider"], 9002},
    {"joven", "Joven", ["jóvenes", "jovenes", "chavos"], 9003},
    {"apoyo", "Apoyo", [], 9003},
    {"anfitrion", "Anfitrión", ["anfitriona"], 9003},
    {"invitado", "Invitado", ["invitada", "invitados", "visitas"], 9004}
  ]

  @doc "Crea los grupos (y, si faltan, categorías y roles) de la organización."
  def seed!(org) do
    categories? = seed_categories_and_roles!(org)
    for n <- 1..@groups, do: seed_group!(org, n)
    %{groups: @groups, categories_and_roles: categories?}
  end

  defp seed_group!(org, n) do
    group = group(n)
    cm_id = @first_campus + n - 1
    service_time = @first_service_time + n - 1

    Setup.upsert_service_time!(
      %{
        organization_id: org.id,
        cm_id: service_time,
        campus_cm_id: cm_id,
        day_of_week: 4,
        time_of_day: "20:00:00",
        cm_timezone: @timezone
      },
      authorize?: false
    )

    campus =
      Setup.upsert_campus!(
        %{organization_id: org.id, cm_id: cm_id, name: group.name, cm_timezone: @timezone},
        authorize?: false
      )

    Setup.map_campus!(campus, %{service_time_cm_id: service_time}, authorize?: false)
    decorate!(campus, group)
  end

  @doc """
  Pone alias, dirección, anfitrión y coordenadas de prueba a los campus que ya existen
  (por ejemplo, sincronizados de Church Metrics) y se llaman «GP 001 SM 22»… Devuelve
  cuántos encontró.
  """
  def decorate!(org) do
    by_name =
      Campus
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(authorize?: false)
      |> Map.new(&{&1.name, &1})

    for n <- 1..@groups,
        group = group(n),
        campus = by_name[group.name],
        reduce: 0 do
      count -> decorate!(campus, group) && count + 1
    end
  end

  defp decorate!(campus, group) do
    campus = Setup.map_campus!(campus, %{aliases: group.aliases}, authorize?: false)
    Setup.edit_campus!(campus, group.details, authorize?: false)
  end

  defp group(n) do
    {zone, lat, lon, postal} = Enum.at(@zones, rem(n - 1, length(@zones)))
    code = n |> Integer.to_string() |> String.pad_leading(3, "0")

    %{
      n: n,
      code: code,
      name: "GP #{code} #{zone}",
      aliases: ["GP #{code}", "GP #{n}"],
      details: %{
        address: "#{zone}, Cancún, Q.R.",
        city: "Cancún",
        postal_code: postal,
        latitude: Float.round(lat + jitter(n, :lat), 5),
        longitude: Float.round(lon + jitter(n, :lon), 5),
        host_name: host(n),
        host_phone: "998" <> Integer.to_string(1_000_000 + :erlang.phash2({n, :tel}, 9_000_000)),
        notes: "Dato de prueba"
      }
    }
  end

  @doc """
  Da de alta los 100 grupos en la cuenta de Church Metrics de `creds` (un campus y un
  service time de los jueves 20:00 por grupo). Los que ya existen (por slug «GP001»)
  se saltan; si uno quedó sin service time por un error a medias, se le agrega.
  """
  def create_in_cm(creds) do
    with {:ok, existing} <- Client.list(creds, :campuses),
         {:ok, times} <- Client.list(creds, :service_times),
         :ok <- complete_service_times(creds, existing, times) do
      slugs = MapSet.new(existing, & &1["slug"])
      pending = for n <- 1..@groups, g = group(n), not MapSet.member?(slugs, "GP#{g.code}"), do: g

      Enum.reduce_while(pending, {:ok, %{created: 0, existing: @groups - length(pending)}}, fn
        g, {:ok, acc} ->
          case create_group_in_cm(creds, g) do
            :ok -> {:cont, {:ok, %{acc | created: acc.created + 1}}}
            {:error, _} = error -> {:halt, error}
          end
      end)
    end
  end

  defp complete_service_times(creds, existing, times) do
    with_time = MapSet.new(times, &(get_in(&1, ["campus", "id"]) || &1["campus_id"]))

    existing
    |> Enum.filter(
      &(String.match?(&1["slug"] || "", ~r/^GP\d{3}$/) and &1["id"] not in with_time)
    )
    |> Enum.reduce_while(:ok, fn campus, :ok ->
      case create_service_time(creds, campus["id"]) do
        {:ok, _} -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp create_service_time(creds, campus_id) do
    Client.create(creds, :service_times, %{
      campus_id: campus_id,
      day_of_week: 4,
      time_of_day: "2000-01-01T20:00:00Z",
      timezone: @cm_timezone,
      relation_to_sunday: ReportesCm.ChurchMetrics.Campuses.relation_to_sunday(4)
    })
  end

  defp create_group_in_cm(creds, g) do
    with {:ok, %{"id" => campus_id}} <-
           Client.create(creds, :campuses, %{
             slug: "GP#{g.code}",
             description: g.name,
             timezone: @cm_timezone,
             active: true
           }),
         {:ok, _} <-
           Client.create(creds, :service_times, %{
             campus_id: campus_id,
             day_of_week: 4,
             time_of_day: "2000-01-01T20:00:00Z",
             timezone: @cm_timezone,
             relation_to_sunday: ReportesCm.ChurchMetrics.Campuses.relation_to_sunday(4)
           }) do
      :ok
    end
  end

  # ±0.004° (~450 m) fijo por grupo: los puntos no se encimen y no cambian entre corridas.
  defp jitter(n, axis), do: :erlang.phash2({n, axis}, 1000) / 1000 * 0.008 - 0.004

  defp host(n) do
    "#{Enum.at(@first_names, rem(n * 7, length(@first_names)))} " <>
      Enum.at(@last_names, rem(n * 3, length(@last_names)))
  end

  # Solo si la organización no tiene nada propio: no pisa lo sincronizado de CM.
  defp seed_categories_and_roles!(org) do
    empty? =
      Enum.all?([Category, RoleMapping], fn r ->
        r |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false) == []
      end)

    if empty? do
      by_cm_id =
        Map.new(@categories, fn {cm_id, name} ->
          {cm_id,
           Setup.upsert_category!(
             %{
               organization_id: org.id,
               cm_id: cm_id,
               name: name,
               kind: "Attendance",
               format: "number"
             },
             authorize?: false
           )}
        end)

      for {key, label, synonyms, cm_id} <- @roles do
        Setup.create_role_mapping!(
          %{
            organization_id: org.id,
            key: key,
            label: label,
            synonyms: synonyms,
            category_id: Map.fetch!(by_cm_id, cm_id).id
          },
          authorize?: false
        )
      end
    end

    empty?
  end
end
