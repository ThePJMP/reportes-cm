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

  # Las que cuentan las métricas (ReportesCm.Metrics): la cuenta demo de CM no las trae.
  @metric_categories ~w(supervisores lideres jovenes invitados)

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

  @doc "Crea en la cuenta de CM las categorías que usan las métricas y aún no existen."
  def ensure_categories(creds) do
    with {:ok, existing} <- Client.list(creds, :categories) do
      have = MapSet.new(existing, &ReportesCm.Reports.Resolver.normalize(&1["name"] || ""))
      names = ["Supervisores", "Líderes", "Jóvenes", "Invitados"]

      for name <- names,
          not MapSet.member?(have, ReportesCm.Reports.Resolver.normalize(name)),
          reduce: :ok do
        :ok ->
          case Client.create(creds, :categories, %{name: name, format: "number", kind: "Other"}) do
            {:ok, _} -> :ok
            {:error, _} = error -> error
          end

        error ->
          error
      end
    end
  end

  @doc """
  Publica en CM las asistencias de las últimas `weeks` semanas (jueves ya pasados) de
  los campus «GP NNN» ya sincronizados, con tendencias distintas (sube, estable, baja,
  irregular) para que el mapa y las métricas tengan algo que mostrar. Usa las 4 categorías de
  las métricas (ver `ensure_categories/1`); son `weeks × 100 × 4` registros (límite de CM: 5000/h).
  """
  def backfill_history(org, weeks \\ 8, today \\ Date.utc_today()) do
    creds = %{email: org.cm_email, api_key: org.cm_api_key}
    mapping = ReportesCm.Reports.Mapping.load(org)

    categories =
      Enum.filter(
        mapping.categories,
        &(ReportesCm.Reports.Resolver.normalize(&1.name) in @metric_categories)
      )

    thursdays = last_thursdays(today, weeks)

    bodies =
      for %{name: "GP " <> _ = name} = campus <- mapping.campuses,
          campus.service_time_cm_id && campus.time_of_day,
          n = group_number(name),
          category <- categories,
          {date, i} <- Enum.with_index(thursdays) do
        %{
          campus_id: campus.cm_id,
          category_id: category.cm_id,
          service_time_id: campus.service_time_cm_id,
          service_date_time: "#{date}T#{campus.time_of_day}Z",
          service_timezone: campus.cm_timezone,
          value: history_value(n, category.cm_id, i, length(thursdays)),
          replaces: true
        }
      end

    bodies
    |> Task.async_stream(&Client.create_record(creds, &1),
      max_concurrency: 4,
      timeout: :infinity
    )
    |> Enum.reduce_while({:ok, 0}, fn
      {:ok, {:ok, _}}, {:ok, n} ->
        {:cont, {:ok, n + 1}}

      {:ok, {:error, error}}, {:ok, n} ->
        if(exists?(error), do: {:cont, {:ok, n}}, else: {:halt, {:error, error}})
    end)
  end

  # Al repetir el comando, CM rechaza lo que ya publicó (422 «A record … already exists»).
  defp exists?({:http, 422, %{"errors" => %{"base" => [msg | _]}}}), do: msg =~ "already exists"
  defp exists?(_), do: false

  defp group_number(name) do
    case Regex.run(~r/^GP (\d+)/, name) do
      [_, n] -> String.to_integer(n)
      _ -> nil
    end
  end

  defp last_thursdays(today, weeks) do
    back = rem(Date.day_of_week(today) - 4 + 7, 7)
    back = if back == 0, do: 7, else: back
    last = Date.add(today, -back)
    for w <- (weeks - 1)..0//-1, do: Date.add(last, -7 * w)
  end

  # Base por grupo y categoría, con pendiente según el grupo (n rem 4) y un poco de ruido.
  defp history_value(n, category, i, total) do
    base = 3 + :erlang.phash2({n, category}, 8)
    noise = :erlang.phash2({n, category, i}, 3) - 1

    trend =
      case rem(n, 4) do
        0 -> i * 0.6
        1 -> 0
        2 -> (total - 1 - i) * 0.6
        3 -> if(rem(i, 2) == 0, do: 2, else: -2)
      end

    max(0, round(base + trend + noise))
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
