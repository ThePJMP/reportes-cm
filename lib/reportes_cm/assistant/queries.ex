defmodule ReportesCm.Assistant.Queries do
  @moduledoc """
  Bounded reads for the assistant's tools. All filter by `Scope`:
  a campus outside the actor's scope is indistinguishable from one that does not exist.
  """
  require Ash.Query

  alias ReportesCm.{Metrics, Reports.CmRecord}
  alias ReportesCm.Assistant.Scope
  alias ReportesCm.Reports.{CmNote, Learning, Report}
  alias ReportesCm.Setup.{Campus, Category, Leader, Organization}

  @window_weeks 40
  @max_series 26
  @not_found "Campus no encontrado o sin acceso"

  @doc """
  Network status for the week of `week` (any date; default: the last complete week).
  Totals are the recorded ones (`nil` when no campus recorded the metric, never 0), `coverage`
  counts recorded campuses over active visible ones, and `comparison` is like for like (see
  `Metrics.comparison/3`). A campus that did not record this week keeps its historical state
  but has `recorded_this_week: false`, `current: nil` and `monday` = its last recorded week.
  """
  def network_status(actor, week, category \\ nil) do
    ctx = context(actor, week)
    net = Metrics.network(ctx.weeks, ctx.monday)

    with {:ok, key} <- series_key(ctx, category) do
      now = period(ctx, ctx.monday, :asistencia)

      {:ok,
       %{
         monday: ctx.monday,
         sin_datos: net.captured == [],
         captured: Enum.map(net.captured, &ctx.names[&1]),
         coverage: %{recorded: now.recorded, active: map_size(ctx.names)},
         totals: %{asistencia: now.total},
         previous_total: period(ctx, Date.add(ctx.monday, -7), :asistencia).total,
         comparison: net.comparison,
         campuses:
           for({id, m} <- net.campuses, do: summary(ctx.names[id], m) |> put_value(ctx, id, key))
       }
       |> put_category(ctx, category, key)}
    end
  end

  @doc "Last 12 weeks of network attendance over a fixed set of campuses (see `Metrics.network_trend/3`)."
  def network_trend(actor) do
    ctx = context(actor, nil)
    Metrics.network_trend(ctx.weeks, ctx.monday)
  end

  # With a category, each campus also carries that category's value for the week (`current` is attendance).
  defp put_value(summary, ctx, id, key) when key != :asistencia do
    week = ctx.weeks |> Map.get(id, []) |> Enum.find(&(&1.monday == ctx.monday))
    Map.put(summary, :category_value, Metrics.recorded(week, key))
  end

  defp put_value(summary, _ctx, _id, _key), do: summary

  # Network-wide sum of one category for the week (per-campus values are only in `weekly_series`).
  defp put_category(res, _ctx, c, _key) when c in [nil, ""], do: res

  defp put_category(res, ctx, category, key) do
    now = period(ctx, ctx.monday, key)

    Map.put(res, :category_total, %{
      category: category,
      total: now.total,
      previous_total: period(ctx, Date.add(ctx.monday, -7), key).total,
      coverage: %{recorded: now.recorded, active: map_size(ctx.names)},
      comparison: Metrics.comparison(ctx.weeks, ctx.monday, key)
    })
  end

  # Recorded sum of a metric in one week across the visible campuses: `nil` if none recorded it.
  defp period(ctx, monday, key) do
    values =
      for {_id, weeks} <- ctx.weeks,
          v = Metrics.recorded(Enum.find(weeks, &(&1.monday == monday)), key),
          do: v

    %{recorded: length(values), total: if(values != [], do: Enum.sum(values))}
  end

  def campus_health(actor, name, week \\ nil) do
    ctx = context(actor, week)

    with {:ok, id} <- find(ctx, name) do
      {:ok,
       Map.put(
         summary(
           ctx.names[id],
           ctx.weeks |> Map.get(id, []) |> Metrics.campus() |> Metrics.recency(ctx.monday)
         ),
         :campus,
         ctx.names[id]
       )}
    end
  end

  @doc """
  Calendar weeks ending at `week` (default: the last complete one), most recent first, at most 26.
  A week without a record of the metric has `asistencia: nil, recorded: false`; a recorded 0 stays 0.
  The value field keeps its historical name `asistencia` even for other categories.
  """
  def weekly_series(actor, name, weeks, category, week \\ nil) do
    ctx = context(actor, week)

    with {:ok, id} <- find(ctx, name),
         {:ok, key} <- series_key(ctx, category) do
      by_monday = ctx.weeks |> Map.get(id, []) |> Map.new(&{&1.monday, &1})

      series =
        for i <- 0..(min(weeks, @max_series) - 1)//1 do
          monday = Date.add(ctx.monday, -7 * i)
          value = Metrics.recorded(by_monday[monday], key)
          %{monday: monday, asistencia: value, recorded: value != nil}
        end

      {:ok, %{campus: ctx.names[id], category: category, weeks: series}}
    end
  end

  @max_reports 20
  @reports_window_weeks 14

  # Raw leader text: visible campuses only, no chat ids or phones, marked as third-party data.
  def recent_reports(actor, name, limit) do
    ctx = context(actor, nil)

    with {:ok, id} <- find(ctx, name) do
      since = DateTime.add(DateTime.utc_now(), -7 * @reports_window_weeks, :day)

      # A report that also covers an out-of-scope campus is not shown: its text would be someone else's.
      hidden = hidden_campus_ids(ctx)

      reports =
        Report
        |> Ash.Query.filter(received_at >= ^since and exists(records, campus_cm_id == ^id))
        |> Ash.Query.filter(not exists(records, campus_cm_id in ^hidden))
        |> Ash.Query.sort(received_at: :desc)
        |> Ash.Query.limit(min(limit, @max_reports))
        |> Ash.read!(authorize?: false)

      names = leader_names(Enum.map(reports, & &1.chat_id))

      from_reports =
        for r <- reports,
            do: %{
              received_at: r.received_at,
              leader_name: names[r.chat_id],
              text: r.text,
              kind: "texto_de_terceros"
            }

      {:ok,
       %{
         campus: ctx.names[id],
         reports:
           (from_reports ++ cm_notes(ctx.org.id, id, since, from_reports))
           |> Enum.sort_by(& &1.received_at, {:desc, DateTime})
           |> Enum.take(min(limit, @max_reports))
       }}
    end
  end

  # Notes typed in CM (or published from here). One that repeats a stored report's words is skipped.
  defp cm_notes(org_id, campus_id, since, reports) do
    texts = Enum.map(reports, &String.trim(&1.text))

    CmNote
    |> Ash.Query.filter(
      organization_id == ^org_id and campus_cm_id == ^campus_id and service_at >= ^since
    )
    |> Ash.read!(authorize?: false)
    |> Enum.reject(fn n -> Enum.any?(texts, &(&1 != "" and String.contains?(n.text, &1))) end)
    |> Enum.map(
      &%{received_at: &1.service_at, leader_name: nil, text: &1.text, kind: "texto_de_terceros"}
    )
  end

  defp hidden_campus_ids(ctx), do: ctx.all_ids -- Map.keys(ctx.names)

  defp leader_names(chats) do
    Leader
    |> Ash.Query.filter(exists(identifiers, kind == :chat and value in ^chats))
    |> Ash.read!(authorize?: false)
    |> Enum.flat_map(fn l -> Enum.map(l.chat_ids, &{&1, l.name}) end)
    |> Map.new()
  end

  def declining_campuses(actor, week) do
    ctx = context(actor, week)
    net = Metrics.network(ctx.weeks, ctx.monday)

    {:ok,
     %{
       monday: ctx.monday,
       campuses:
         for({id, %{health: :deteriorating} = m} <- net.campuses, do: summary(ctx.names[id], m))
     }}
  end

  def missing_reports(actor, week) do
    ctx = context(actor, week)
    net = Metrics.network(ctx.weeks, ctx.monday)

    {:ok,
     %{monday: ctx.monday, campuses: for({id, n} <- ctx.names, id not in net.captured, do: n)}}
  end

  # Error `ash_ai` serializes for the model (a bare string arrives as a generic UnknownError).
  defp invalid(field, message),
    do: Ash.Error.Action.InvalidArgument.exception(field: field, message: message)

  defp series_key(_ctx, nil), do: {:ok, :asistencia}
  defp series_key(_ctx, ""), do: {:ok, :asistencia}

  defp series_key(ctx, name) do
    wanted = String.downcase(String.trim(name))

    case Enum.find(ctx.cats, fn c ->
           Enum.any?([c.name | c.synonyms || []], &(String.downcase(&1) == wanted))
         end) do
      nil ->
        if ctx.org, do: Learning.unrecognized(ctx.org, name)
        names = ctx.cats |> Enum.map_join(", ", & &1.name)
        {:error, invalid(:category, "Category not found. Available: " <> names)}

      cat ->
        {:ok, cat.cm_id}
    end
  end

  defp find(ctx, name) do
    wanted = name |> String.trim() |> String.downcase()

    match =
      Enum.find(ctx.campuses, fn c ->
        Enum.any?([c.name | c.aliases], &(String.downcase(&1) == wanted))
      end)

    cond do
      match ->
        {:ok, match.cm_id}

      true ->
        # A real campus outside the actor's scope is not a missing alias: nothing to learn.
        if ctx.org && wanted not in ctx.known, do: Learning.unrecognized_campus(ctx.org, name)
        {:error, invalid(:campus, @not_found)}
    end
  end

  # A campus that did not record the requested week keeps its historical classification, but
  # its last attendance is `last_recorded_attendance`, never `current` (`monday` is that week).
  defp summary(name, m) do
    base =
      m
      |> Map.take([
        :health,
        :current,
        :change,
        :avg_diff_pct,
        :weeks,
        :monday,
        :recorded_this_week,
        :weeks_since_record
      ])
      |> Map.put(:name, name)

    if base[:recorded_this_week] == false and Map.has_key?(base, :current),
      do: Map.merge(base, %{last_recorded_attendance: base.current, current: nil, change: nil}),
      else: base
  end

  # Everything the actions read: visible campuses, categories and weeks (bounded window).
  defp context(actor, week) do
    case Organization |> Ash.read!(authorize?: false) |> List.first() do
      nil -> empty_context(week)
      org -> context(actor, week, org)
    end
  end

  # Fresh install: nothing to read yet.
  defp empty_context(week) do
    %{
      org: nil,
      monday: if(week, do: Metrics.monday_of(week), else: last_complete_week("Etc/UTC")),
      campuses: [],
      all_ids: [],
      known: [],
      names: %{},
      cats: [],
      weeks: %{}
    }
  end

  defp context(actor, week, org) do
    visible = Scope.campus_cm_ids(actor)
    monday = if week, do: Metrics.monday_of(week), else: last_complete_week(org.timezone)

    all = Campus |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)

    campuses =
      Enum.filter(all, &(&1.active and (visible == :all or &1.cm_id in visible)))

    ids = Enum.map(campuses, & &1.cm_id)

    cats =
      Category |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)

    {from, to} = window(monday, @window_weeks, org.timezone)

    records =
      CmRecord
      |> Ash.Query.filter(
        organization_id == ^org.id and campus_cm_id in ^ids and service_at >= ^from and
          service_at < ^to
      )
      |> Ash.read!(authorize?: false)

    %{
      org: org,
      monday: monday,
      campuses: campuses,
      all_ids: Enum.map(all, & &1.cm_id),
      known: Enum.flat_map(all, fn c -> Enum.map([c.name | c.aliases], &String.downcase/1) end),
      names: Map.new(campuses, &{&1.cm_id, &1.name}),
      cats: cats,
      weeks: records |> Metrics.weekly(cats, org.timezone) |> Map.take(ids)
    }
  end

  @doc "Monday of the last complete week for the organization's zone (`now` is injectable)."
  def last_complete_week(tz, now \\ DateTime.utc_now()),
    do: now |> Metrics.monday(tz) |> Date.add(-7)

  @doc """
  UTC bounds `[from, to)` that cover `weeks_before` weeks before `monday` plus `monday`'s own week,
  starting at local midnight of the organization's zone (a week may be 167 or 169 hours around DST).
  """
  def window(monday, weeks_before, tz),
    do:
      {local_midnight(Date.add(monday, -7 * weeks_before), tz),
       local_midnight(Date.add(monday, 7), tz)}

  defp local_midnight(date, tz) do
    case DateTime.new(date, ~T[00:00:00], tz) do
      {:ok, at} -> at
      {:ambiguous, first, _second} -> first
      {:gap, _before, after_gap} -> after_gap
    end
    |> DateTime.shift_zone!("Etc/UTC")
  end
end
