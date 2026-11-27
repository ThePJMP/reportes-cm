defmodule ReportesCm.Demo do
  @moduledoc """
  Sample data: Small Groups (20 for tests, 40 for the final demo; see `size/1`)
  spread across New York City (campuses named "SG 001 Harlem" with alias
  "SG 001", address, host and approximate coordinates) and, if the organization
  has none yet, sample categories and roles. Idempotent: safe to run again.

  `seed!/1` uses fake Church Metrics ids (range 900 000+): good for testing the bot
  without touching CM. To publish for real to a demo account: `create_in_cm/1`, sync and
  `decorate!/1`.
  """
  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Demo.{Curves, Zones}
  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Campus, Category}

  require Ash.Query
  require Logger

  @groups 40
  @test_groups 20
  @first_campus 900_001
  @first_service_time 800_001
  @timezone "America/New_York"
  # Church Metrics (Rails) name for New York time.
  @cm_timezone "Eastern Time (US & Canada)"

  # {key, cm_id, CM kind, format, what leaders call them}
  @categories [
    {:attendance, 9001, "Attendance", "number", ["adults", "attendance", "people"]},
    {:kids, 9002, "Other", "number", ["kids", "children"]},
    {:guests, 9003, "Other", "number",
     ["first timers", "first-time guests", "first time guests", "visitors", "new"]},
    {:salvations, 9004, "Salvations", "number", ["salvations", "decisions", "saved"]},
    {:rededications, 9005, "Other", "number", ["rededications", "recommitments"]},
    {:contributions, 9006, "Contributions", "currency", ["offering", "giving", "contributions"]},
    {:leaders, 9007, "Other", "number",
     ["emerging leaders", "leaders in training", "apprentice", "apprentices"]}
  ]

  @doc "How many groups to create: `:test` (quick tests) or `:demo` (final demo)."
  def size(:test), do: @test_groups
  def size(:demo), do: @groups

  @doc "Creates the organization's groups (and, if missing, categories with their synonyms)."
  def seed!(org, groups \\ @groups) do
    categories? = seed_categories_and_roles!(org)
    for n <- 1..groups, do: seed_group!(org, n)
    seed_history!(org)
    reports = ReportesCm.Demo.Reports.seed!(org)
    %{groups: groups, categories_and_roles: categories?, reports: reports}
  end

  @doc """
  Destroys this org's campuses, service times, CM records, reports (and their records/photos),
  leaders (with identifiers, links, events). Categories stay. One transaction. → `%{campuses: n}`.
  """
  def reset_local!(org) do
    import Ecto.Query
    alias ReportesCm.Repo

    {:ok, result} =
      Repo.transaction(fn ->
        reports =
          from(r in "reports",
            where: r.organization_id == type(^org.id, :binary_id),
            select: r.id
          )

        Repo.delete_all(from(rr in "report_records", where: rr.report_id in subquery(reports)))

        for table <- ~w(report_photos reports cm_records leaders service_times) do
          Repo.delete_all(from(t in table, where: t.organization_id == type(^org.id, :binary_id)))
        end

        {n, _} =
          Repo.delete_all(
            from(c in "campuses", where: c.organization_id == type(^org.id, :binary_id))
          )

        %{campuses: n}
      end)

    result
  end

  defp seed_group!(org, n) do
    group = group(n)
    cm_id = @first_campus + n - 1
    service_time = @first_service_time + n - 1

    # A campus with this name already there (e.g. synced from CM): decorate it, add no fake twin.
    if existing =
         Campus
         |> Ash.Query.filter(organization_id == ^org.id and name == ^group.name)
         |> Ash.read!(authorize?: false)
         |> List.first() do
      decorate_campus!(existing, group)
    else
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
      decorate_campus!(campus, group)
    end
  end

  @doc """
  Sets sample alias, address, host and coordinates on campuses that already exist
  (e.g. synced from Church Metrics) and are named "SG 001 Harlem"… Returns
  how many it found.
  """
  def decorate!(org, groups \\ @groups) do
    by_name =
      Campus
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(authorize?: false)
      |> Map.new(&{&1.name, &1})

    for n <- 1..groups,
        group = group(n),
        campus = by_name[group.name],
        reduce: 0 do
      count -> decorate_campus!(campus, group) && count + 1
    end
  end

  defp decorate_campus!(campus, group) do
    campus = Setup.map_campus!(campus, %{aliases: group.aliases}, authorize?: false)
    Setup.edit_campus!(campus, group.details, authorize?: false)
  end

  defp group(n) do
    z = Enum.at(Zones.groups(), n - 1)

    Map.put(z, :details, %{
      address: z.address,
      city: "New York",
      postal_code: z.postal_code,
      latitude: z.lat,
      longitude: z.lon,
      host_name: z.host_name,
      host_phone: z.host_phone,
      notes: "Demo data"
    })
  end

  @doc "Creates in CM the demo categories that its account does not have yet (by name)."
  def ensure_categories_in_cm(creds) do
    with {:ok, existing} <- Client.list(creds, :categories) do
      have = MapSet.new(existing, & &1["name"])

      for {key, _id, kind, format, _} <- @categories,
          name = Curves.category_name(key),
          not MapSet.member?(have, name),
          reduce: :ok do
        :ok ->
          case Client.create(creds, :categories, %{name: name, kind: kind, format: format}) do
            {:ok, _} -> :ok
            {:error, _} = error -> error
          end

        error ->
          error
      end
    end
  end

  @doc """
  Creates the 40 groups in the Church Metrics account of `creds` (one campus and one
  Thursday 20:00 service time per group). Those that already exist (by slug "SG001")
  are skipped; if one was left without a service time by a partial error, it gets one.
  """
  def create_in_cm(creds, groups \\ @groups) do
    with :ok <- ensure_categories_in_cm(creds),
         {:ok, existing} <- Client.list(creds, :campuses),
         {:ok, times} <- Client.list(creds, :service_times),
         :ok <- complete_service_times(creds, existing, times) do
      slugs = MapSet.new(existing, & &1["slug"])
      pending = for n <- 1..groups, g = group(n), not MapSet.member?(slugs, "SG#{g.code}"), do: g

      Enum.reduce_while(pending, {:ok, %{created: 0, existing: groups - length(pending)}}, fn
        g, {:ok, acc} ->
          case create_group_in_cm(creds, g) do
            :ok -> {:cont, {:ok, %{acc | created: acc.created + 1}}}
            {:error, _} = error -> {:halt, error}
          end
      end)
    end
  end

  # The demo categories present in the org, `[{key, category}]`. If the admin has not chosen which
  # categories count yet, adults and kids are set to sum so there is something to chart
  # (change it in /admin/config).
  defp demo_categories(org) do
    all =
      Category
      |> Ash.Query.filter(organization_id == ^org.id and active == true)
      |> Ash.read!(authorize?: false)
      |> Category.leaves()

    found =
      for key <- Curves.keys(),
          c <- [Enum.find(all, &(&1.name == Curves.category_name(key)))],
          c,
          do: {key, c}

    if Enum.any?(all, &ReportesCm.Metrics.bucket/1) do
      found
    else
      for {key, c} <- found do
        if key in [:attendance, :kids],
          do: {key, Setup.classify_category!(c, %{metric: :suma}, authorize?: false)},
          else: {key, c}
      end
    end
  end

  # One row per synced "SG NNN" campus × demo category × past Thursday that has a value
  # (`nil` = silent week: no row, never a zero).
  defp history_entries(org, weeks, today) do
    mapping = ReportesCm.Reports.Mapping.load(org)
    categories = demo_categories(org)
    thursdays = last_thursdays(today, weeks)

    for %{name: "SG " <> _ = name} = campus <- mapping.campuses,
        campus.service_time_cm_id && campus.time_of_day,
        n = group_number(name),
        n in 1..40,
        group = Enum.at(Zones.groups(), n - 1),
        {key, category} <- categories,
        {date, i} <- Enum.with_index(thursdays),
        value = Curves.value(group, key, i, weeks) do
      %{campus: campus, n: n, key: key, category: category, date: date, i: i, value: value}
    end
  end

  @doc """
  Publishes to CM the last `weeks` weeks (past Thursdays) of the demo categories for the
  already-synced "SG NNN" campuses, shaped by each group's profile (`Demo.Curves`).
  Default 14 weeks × 40 groups × 7 categories ≈ 3,900 records (CM limit: 5,000/h). Safe to
  repeat: what CM already has is skipped.
  """
  def backfill_history(org, weeks \\ 14, today \\ Date.utc_today()) do
    creds = %{email: org.cm_email, api_key: org.cm_api_key}

    bodies =
      for e <- history_entries(org, weeks, today) do
        %{
          campus_id: e.campus.cm_id,
          category_id: e.category.cm_id,
          service_time_id: e.campus.service_time_cm_id,
          service_date_time: "#{e.date}T#{e.campus.time_of_day}Z",
          service_timezone: e.campus.cm_timezone,
          value: e.value,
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

  @doc """
  Publishes to CM the leaders' notes for the same weeks: one note per campus and Thursday
  (CM allows one), the week's report texts joined. Create-only: a note CM already has
  (matched by campus and service time) is never touched, so repeating it, even after the
  rolling window shifts, writes nothing already there. Reads CM before any write; if that
  fails nothing is written. `{:ok, %{created:, preserved:, skipped:, failed:}}` | `{:error, reason}`.
  """
  def backfill_notes(org, weeks \\ 14, today \\ Date.utc_today(), opts \\ []) do
    creds = %{email: org.cm_email, api_key: org.cm_api_key}
    thursdays = last_thursdays(today, weeks)
    bodies = note_bodies(org, weeks, today)

    # CM files a Thursday-evening service one week above `History.week_reference/1`: look one past the end.
    first = ReportesCm.ChurchMetrics.History.week_reference(List.first(thursdays))

    weeks_range =
      first..(ReportesCm.ChurchMetrics.History.week_reference(List.last(thursdays)) + 1)

    with {:ok, existing} <- existing_note_keys(creds, weeks_range) do
      {have, missing} = Enum.split_with(bodies, &MapSet.member?(existing, note_key(&1)))

      # dry_run: true reads CM and reports what it would create, writing nothing.
      results =
        if opts[:dry_run] do
          Enum.map(missing, fn _ -> :created end)
        else
          missing
          |> Task.async_stream(&post_note(creds, &1), max_concurrency: 4, timeout: :infinity)
          |> Enum.map(fn {:ok, r} -> r end)
        end

      {:ok,
       %{
         created: Enum.count(results, &(&1 == :created)),
         preserved: length(have),
         skipped: Enum.count(results, &(&1 == :skipped)),
         failed: Enum.count(results, &(&1 == :failed))
       }}
    end
  end

  @doc "The notes `backfill_notes/4` intends to publish (POST bodies), nothing sent."
  def note_bodies(org, weeks \\ 14, today \\ Date.utc_today()) do
    mapping = ReportesCm.Reports.Mapping.load(org)
    thursdays = last_thursdays(today, weeks)

    for %{name: "SG " <> _ = name} = campus <- mapping.campuses,
        campus.service_time_cm_id && campus.time_of_day,
        n = group_number(name),
        n in 1..40,
        group = Enum.at(Zones.groups(), n - 1),
        {date, i} <- Enum.with_index(thursdays),
        texts = ReportesCm.Demo.Stories.notes(group, i),
        texts != [] do
      %{
        campus_id: campus.cm_id,
        service_time_id: campus.service_time_cm_id,
        service_date_time: local_to_utc_iso(date, campus.time_of_day),
        service_timezone: campus.cm_timezone,
        text: Enum.join(texts, "\n\n")
      }
    end
  end

  # CM's Input screen files a note by the real UTC instant of the service (Thursday 20:00 New York
  # is Friday 00:00Z/01:00Z). Writing the local clock time with a "Z" left the note unattached.
  # Demo campuses are all in @timezone.
  defp local_to_utc_iso(date, time_of_day) do
    date
    |> DateTime.new!(Time.from_iso8601!(to_string(time_of_day)), @timezone)
    |> DateTime.shift_zone!("Etc/UTC")
    |> DateTime.to_iso8601()
  end

  defp existing_note_keys(creds, weeks) do
    Enum.reduce_while(weeks, {:ok, MapSet.new()}, fn week, {:ok, keys} ->
      case Client.list_notes(creds, week) do
        {:ok, rows} -> {:cont, {:ok, Enum.reduce(rows, keys, &MapSet.put(&2, note_key(&1)))}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  # A CM note is identified by its campus and service moment.
  defp note_key(%{"service_date_time" => at} = n),
    do: {get_in(n, ["campus", "id"]) || n["campus_id"], utc_seconds(at)}

  defp note_key(%{service_date_time: at, campus_id: id}), do: {id, utc_seconds(at)}

  defp utc_seconds(at) do
    {:ok, dt, _} = DateTime.from_iso8601(at)
    DateTime.to_unix(dt)
  end

  # POST only. A 422 "already exists" means CM has it after all: left as is, never PUT.
  defp post_note(creds, body) do
    case Client.create_note(creds, body) do
      {:ok, _} ->
        :created

      {:error, {:http, 422, _} = error} ->
        Logger.info(
          "CM note not created (#{body.campus_id} #{body.service_date_time}): #{inspect(error)}"
        )

        if(exists?(error), do: :skipped, else: :failed)

      {:error, _} ->
        :failed
    end
  end

  @doc """
  Same history as `backfill_history/3`, written straight to the local `cm_records` table with
  fake ids (no Church Metrics involved). Idempotent. Returns how many rows it wrote.
  """
  def seed_history!(org, weeks \\ 14, today \\ Date.utc_today()) do
    taken =
      ReportesCm.Reports.CmRecord
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(authorize?: false)
      |> MapSet.new(&{&1.campus_cm_id, &1.category_cm_id, &1.week_reference})

    entries = history_entries(org, weeks, today)

    # Records already there (e.g. synced from CM) are not duplicated under fake ids.
    for e <- entries,
        not MapSet.member?(
          taken,
          {e.campus.cm_id, e.category.cm_id,
           ReportesCm.ChurchMetrics.History.week_reference(e.date)}
        ) do
      Ash.create!(
        ReportesCm.Reports.CmRecord,
        %{
          organization_id: org.id,
          cm_id: 5_000_000 + e.n * 10_000 + key_index(e.key) * 100 + e.i,
          campus_cm_id: e.campus.cm_id,
          category_cm_id: e.category.cm_id,
          service_time_cm_id: e.campus.service_time_cm_id,
          service_at: DateTime.new!(e.date, Time.from_iso8601!(to_string(e.campus.time_of_day))),
          timezone: e.campus.cm_timezone,
          week_reference: ReportesCm.ChurchMetrics.History.week_reference(e.date),
          value: e.value
        },
        authorize?: false
      )
    end

    length(entries)
  end

  defp key_index(key), do: Enum.find_index(Curves.keys(), &(&1 == key))

  # When the command is repeated, CM rejects what was already published (422 "A record … already exists").
  defp exists?({:http, 422, %{"errors" => %{"base" => [msg | _]}}}), do: msg =~ "already exists"
  defp exists?({:http, 422, body}) when is_binary(body), do: body =~ "already exists"
  defp exists?({:http, 422, %{} = body}), do: inspect(body) =~ "already exists"
  defp exists?(_), do: false

  defp group_number(name) do
    case Regex.run(~r/^SG (\d+)/, name) do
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

  defp complete_service_times(creds, existing, times) do
    with_time = MapSet.new(times, &(get_in(&1, ["campus", "id"]) || &1["campus_id"]))

    existing
    |> Enum.filter(
      &(String.match?(&1["slug"] || "", ~r/^SG\d{3}$/) and &1["id"] not in with_time)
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
             slug: "SG#{g.code}",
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

  # Only if the organization has nothing of its own: does not overwrite what was synced from CM.
  defp seed_categories_and_roles!(org) do
    names =
      Category
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(authorize?: false)
      |> MapSet.new(& &1.name)

    for {key, cm_id, kind, format, synonyms} <- @categories,
        not MapSet.member?(names, Curves.category_name(key)) do
      Setup.upsert_category!(
        %{
          organization_id: org.id,
          cm_id: cm_id,
          name: Curves.category_name(key),
          kind: kind,
          format: format,
          synonyms: synonyms
        },
        authorize?: false
      )
    end

    MapSet.size(names) == 0
  end
end
