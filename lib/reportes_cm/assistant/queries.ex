defmodule ReportesCm.Assistant.Queries do
  @moduledoc """
  Bounded reads for the assistant's tools. All filter by `Scope`:
  a campus outside the actor's scope is indistinguishable from one that does not exist.
  """
  require Ash.Query

  alias ReportesCm.{Metrics, Overview, Reports.CmRecord}
  alias ReportesCm.Assistant.Scope
  alias ReportesCm.Reports.{CmNote, Learning, Report}
  alias ReportesCm.Setup.{Campus, Category, Leader, Organization}

  @window_weeks 40
  @max_series 26
  @not_found "Campus not found or no access"

  @doc """
  Network status for the week of `week` (any date; default: the last complete week).
  Totals are the recorded ones (`nil` = no campus recorded a value; a recorded 0 stays 0), `coverage`
  counts recorded campuses over active visible ones, and `comparison` is like for like (see
  `Metrics.comparison/3`). A campus that did not record this week keeps its historical state
  but has `recorded_this_week: false`, `current: nil` and `monday` = its last recorded week.
  """
  def network_status(actor, week, category \\ nil) do
    ctx = context(actor, week)
    net = Metrics.network(ctx.weeks, ctx.monday)

    with {:ok, cat} <- resolve_category(ctx, category) do
      key = if cat, do: cat.cm_id, else: :asistencia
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
       |> put_category(ctx, cat, key)}
    end
  end

  @max_no_record 10

  @doc """
  Executive overview of the week of `week` (default: last complete; a future week is an error).
  It reuses `Overview.build/2` (its criteria and limits for `favorable` = celebrate and
  `attention` = accompany) over the same per-campus summaries as `network_status/3`; nothing here
  recomputes a statistic. Only records up to the requested week reach the classification.
  Every group reports `total` (all matching campuses) and `shown`: a bounded list is a subset.
  """
  def network_overview(actor, week) do
    ctx = context(actor, week)

    with {:ok, in_progress?} <- not_future(ctx) do
      net = Metrics.network(ctx.weeks, ctx.monday)
      absent = for {id, _} <- ctx.names, id not in net.captured, do: id
      ov = Overview.build(status(ctx, net), Enum.map(absent, &ctx.names[&1]))

      {:ok,
       %{
         period: %{
           monday: ctx.monday,
           sunday: Date.add(ctx.monday, 6),
           complete: not in_progress?
         },
         data_availability: %{
           coverage: %{recorded: length(net.captured), active: map_size(ctx.names)},
           no_record: no_record(ctx, net, absent),
           limited_history:
             group(
               ov.few_data,
               ov.few_data_campuses,
               &pick(&1, [:name, :current, :weeks, :health, :reason])
             )
         },
         attendance: %{
           recorded_total: period(ctx, ctx.monday, :asistencia).total,
           comparison: net.comparison,
           favorable: group(ov.celebrate_total, ov.celebrate, &finding/1),
           attention: group(ov.accompany_total, ov.accompany, &finding/1)
         }
       }}
    end
  end

  defp group(total, list, fun) do
    %{total: total, shown: length(list), campuses: Enum.map(list, fun)}
  end

  defp pick(summary, keys), do: Map.take(summary, keys)

  defp finding(s) do
    s
    |> pick([:name, :current, :avg_diff_pct, :health, :reason])
    |> Map.put(:change, s.change && Map.take(s.change, [:diff, :pct]))
  end

  # Campuses with no attendance record in the week: most recently recorded first, never-recorded last.
  defp no_record(ctx, net, absent) do
    entries =
      for id <- absent do
        case net.campuses[id] do
          nil -> %{name: ctx.names[id], health: :no_data, reason: :no_attendance_record}
          m -> summary(ctx.names[id], m)
        end
      end
      |> Enum.sort_by(&{&1[:weeks_since_record] || 1_000_000, &1.name})

    shown = Enum.take(entries, @max_no_record)

    group(length(entries), shown, fn s ->
      s
      |> pick([:name, :health, :reason, :weeks_since_record, :last_recorded_attendance])
      |> Map.put(:last_recorded_week, s[:monday])
    end)
  end

  # `{:ok, in_progress?}`: the current week is allowed (and flagged), a later one is not.
  defp not_future(ctx) do
    tz = if ctx.org, do: ctx.org.timezone, else: "Etc/UTC"
    current = Metrics.monday(DateTime.utc_now(), tz)

    case Date.compare(ctx.monday, current) do
      :gt ->
        {:error,
         invalid(
           :week,
           "The requested week is in the future; the current week starts on #{current}. Use a date up to then."
         )}

      order ->
        {:ok, order == :eq}
    end
  end

  defp status(ctx, net) do
    %{
      monday: ctx.monday,
      totals: %{asistencia: period(ctx, ctx.monday, :asistencia).total},
      comparison: net.comparison,
      campuses: for({id, m} <- net.campuses, do: summary(ctx.names[id], m))
    }
  end

  @doc "Last 12 weeks of network attendance over a fixed set of campuses (see `Metrics.network_trend/3`)."
  def network_trend(actor) do
    ctx = context(actor, nil)
    Metrics.network_trend(ctx.weeks, ctx.monday)
  end

  @max_trend_weeks 26
  @trend_window_weeks 12

  @doc """
  Historical network evolution of attendance (or one category) for `weeks` calendar weeks ending
  at `week` (default: last complete; a future week is an error), `newest_first`.

  Two kinds of figure, never interchangeable: `recorded_total` (everything recorded that week, so it
  moves with who reported) and `comparable_total` (the fixed cohort: campuses with a record in the
  anchor week; `nil` for a week where any cohort member has no record). `change` and `trend` use
  only comparable weeks, and never the current in-progress week. The trend is
  `Metrics.trend/1`, the same regression the campus classification uses.
  """
  def network_trend(actor, week, weeks, category) do
    ctx = context(actor, week)

    with {:ok, in_progress?} <- not_future(ctx),
         {:ok, cat} <- resolve_category(ctx, category) do
      key = if cat, do: cat.cm_id, else: :asistencia
      n = weeks |> max(1) |> min(@max_trend_weeks)
      t = Metrics.network_trend(ctx.weeks, ctx.monday, n, key)

      # The in-progress week is partial by definition: shown, never part of a comparison.
      usable = Enum.reject(t.weeks, &(in_progress? and &1.monday == ctx.monday))
      comparable = for w <- usable, w.comparable_total != nil, do: w
      newest_first = Enum.reverse(comparable)

      points = Enum.map(newest_first, &%{monday: &1.monday, asistencia: &1.comparable_total})

      {:ok,
       %{
         category: describe(ctx, cat),
         period: %{
           from: hd(t.weeks).monday,
           to: ctx.monday,
           weeks: n,
           anchor_in_progress: in_progress?
         },
         order: "newest_first",
         active_campuses: map_size(ctx.names),
         cohort:
           %{
             policy: "campuses with a recorded value in the anchor week",
             size: t.campuses,
             comparable_weeks: length(comparable)
           }
           |> put_partial_note(in_progress?),
         weeks: t.weeks |> Enum.reverse() |> Enum.map(&trend_week(&1, ctx, in_progress?)),
         change: change_over(comparable),
         trend: Metrics.trend(points),
         trend_note: trend_note(points, t.campuses)
       }}
    end
  end

  defp put_partial_note(cohort, true),
    do:
      Map.put(
        cohort,
        :note,
        "The anchor week is in progress: the cohort is only the campuses that have recorded so far and may not represent the network."
      )

  defp put_partial_note(cohort, false), do: cohort

  defp trend_week(w, ctx, in_progress?) do
    base = %{
      monday: w.monday,
      recorded_total: w.recorded_total,
      recorded_campuses: w.recorded_campuses,
      cohort_recorded: w.covered,
      comparable_total: w.comparable_total
    }

    if in_progress? and w.monday == ctx.monday, do: Map.put(base, :in_progress, true), else: base
  end

  # First to last comparable week, computed here so the model does no arithmetic.
  defp change_over([_, _ | _] = comparable) do
    first = hd(comparable)
    last = List.last(comparable)
    diff = last.comparable_total - first.comparable_total

    %{
      from: first.monday,
      to: last.monday,
      from_total: first.comparable_total,
      to_total: last.comparable_total,
      diff: diff,
      pct: if(first.comparable_total != 0, do: diff * 100 / first.comparable_total)
    }
  end

  defp change_over(_), do: nil

  # Four distinct reasons for a null trend; never all described as a zero baseline.
  defp trend_note(_points, 0),
    do: "No campus recorded the anchor week: there is no comparison cohort."

  defp trend_note(points, _size) do
    min = Metrics.min_trend()
    in_window = length(Metrics.trend_window(points))

    cond do
      length(points) < min ->
        "Insufficient comparable observations: #{length(points)} comparable weeks, #{min} needed."

      in_window < min ->
        "Insufficient observations within the regression window (last #{@trend_window_weeks} weeks): " <>
          "#{in_window} of #{length(points)} comparable weeks fall inside it, #{min} needed."

      Metrics.trend(points) == nil ->
        "The regression baseline is zero or unusable: no percentage trend can be computed."

      true ->
        nil
    end
  end

  # With a category, each campus also carries that category's value for the week (`current` is attendance).
  defp put_value(summary, ctx, id, key) when key != :asistencia do
    week = ctx.weeks |> Map.get(id, []) |> Enum.find(&(&1.monday == ctx.monday))
    Map.put(summary, :category_value, Metrics.recorded(week, key))
  end

  defp put_value(summary, _ctx, _id, _key), do: summary

  # Network-wide sum of one category for the week (per-campus values are only in `weekly_series`).
  defp put_category(res, _ctx, nil, _key), do: res

  defp put_category(res, ctx, cat, key) do
    now = period(ctx, ctx.monday, key)

    Map.put(res, :category_total, %{
      category: describe(ctx, cat),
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

  @doc """
  One campus's attendance classification for the week of `week` (default: last complete). Besides
  the compact summary: `requested_week`, `last_recorded_week`, the reference average with its
  period, the trend (`pct`, `label`, `weeks` = sample size) and `history_gap`. `reason` is the rule
  that produced `health` (see `Metrics`); both describe recorded attendance only.
  """
  def campus_health(actor, name, week \\ nil) do
    ctx = context(actor, week)

    with {:ok, id} <- find(ctx, name) do
      m = ctx.weeks |> Map.get(id, []) |> Metrics.campus() |> Metrics.recency(ctx.monday)

      {last, summary} = Map.pop(summary(ctx.names[id], m), :monday)
      reference = m[:reference] || %{}

      {:ok,
       Map.merge(summary, %{
         campus: ctx.names[id],
         requested_week: ctx.monday,
         last_recorded_week: last,
         reference_avg: reference[:avg],
         reference_weeks: reference[:weeks],
         reference_from: reference[:from],
         reference_to: reference[:to],
         trend: m[:trend],
         history_gap: m[:avg_gap?] == true
       })}
    end
  end

  @doc """
  Calendar weeks ending at `week` (default: the last complete one), `newest_first`, at most 26.
  Each week is `%{monday, value, recorded}`: no record is `value: nil, recorded: false`; a recorded
  0 stays 0. `category` is the canonical metadata (attendance when none was asked) and `period`
  the first and last Monday returned.
  """
  def weekly_series(actor, name, weeks, category, week \\ nil) do
    ctx = context(actor, week)

    with {:ok, id} <- find(ctx, name),
         {:ok, cat} <- resolve_category(ctx, category) do
      key = if cat, do: cat.cm_id, else: :asistencia
      by_monday = ctx.weeks |> Map.get(id, []) |> Map.new(&{&1.monday, &1})
      n = max(min(weeks, @max_series), 1)

      series =
        for i <- 0..(n - 1) do
          monday = Date.add(ctx.monday, -7 * i)
          value = Metrics.recorded(by_monday[monday], key)
          %{monday: monday, value: value, recorded: value != nil}
        end

      {:ok,
       %{
         campus: ctx.names[id],
         category: describe(ctx, cat),
         period: %{from: List.last(series).monday, to: ctx.monday, weeks: n},
         order: "newest_first",
         weeks: series
       }}
    end
  end

  @doc "Compact catalog of the organization's categories (see `describe/2`)."
  def categories(_actor) do
    # Configuration only: no campuses or records are read.
    cats =
      case Organization |> Ash.read!(authorize?: false) |> List.first() do
        nil ->
          []

        org ->
          Category |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)
      end

    ctx = %{cats: cats}

    {:ok,
     %{currency: ReportesCm.Setup.currency(), categories: Enum.map(cats, &describe(ctx, &1))}}
  end

  # Metadata as configured, nothing inferred from names. Inactive and parent categories stay
  # queryable: they return what was recorded directly under them, children are never summed.
  defp describe(_ctx, nil), do: %{name: "Attendance", unit: "count"}

  defp describe(ctx, cat) do
    children = for c <- ctx.cats, c.parent_cm_id == cat.cm_id, do: c.name
    parent = Enum.find(ctx.cats, &(&1.cm_id == cat.parent_cm_id))
    currency? = cat.format == "currency"

    %{
      name: cat.name,
      synonyms: cat.synonyms || [],
      kind: cat.kind,
      format: cat.format,
      unit: if(currency?, do: "currency", else: "count"),
      currency: if(currency?, do: ReportesCm.Setup.currency()),
      attendance: to_string(Metrics.bucket(cat) || :none),
      parent: parent && parent.name,
      children: children,
      active: cat.active
    }
    |> put_notes(cat, children)
  end

  defp put_notes(d, cat, children) do
    notes =
      Enum.reject(
        [
          children != [] &&
            "Parent category: only values recorded directly under it are returned; children are never summed (query each child).",
          cat.active == false && "Inactive category: values are historical records."
        ],
        &(&1 == false)
      )

    if notes == [], do: d, else: Map.put(d, :notes, notes)
  end

  @max_reports 20
  @reports_window_weeks 14

  # Raw leader text: visible campuses only, no chat ids or phones, marked as third-party data.
  # `week` (any date in it) filters by SERVICE date; without it, by received/service time in the last
  # @reports_window_weeks. `service_date` is the one date the report's records for this campus carry
  # (nil if none or several), never the submission time.
  def recent_reports(actor, name, limit, week \\ nil) do
    ctx = context(actor, nil)

    with {:ok, id} <- find(ctx, name) do
      tz = if ctx.org, do: ctx.org.timezone, else: "Etc/UTC"
      limit = min(limit, @max_reports)
      range = week && week_range(Metrics.monday_of(week), tz)
      since = DateTime.add(DateTime.utc_now(), -7 * @reports_window_weeks, :day)

      # A report that also covers an out-of-scope campus is not shown: its text would be someone else's.
      hidden = hidden_campus_ids(ctx)

      reports =
        Report
        |> Ash.Query.filter(exists(records, campus_cm_id == ^id))
        |> Ash.Query.filter(not exists(records, campus_cm_id in ^hidden))
        |> report_period(id, week, since)
        |> Ash.Query.sort(received_at: :desc)
        |> Ash.Query.limit(limit)
        |> Ash.Query.load(:records)
        |> Ash.read!(authorize?: false)

      names = leader_names(Enum.map(reports, & &1.chat_id))

      from_reports =
        for r <- reports,
            do: %{
              source: "whatsapp_report",
              service_date: service_date(r, id),
              received_at: r.received_at,
              leader_name: names[r.chat_id],
              text: r.text,
              kind: "texto_de_terceros"
            }

      items =
        (from_reports ++ cm_notes(ctx.org, id, range || {since, nil}, from_reports, tz))
        |> Enum.sort_by(&(&1.service_date || DateTime.to_date(&1.received_at)), {:desc, Date})
        |> Enum.take(limit)

      {:ok,
       %{
         campus: ctx.names[id],
         period:
           if(range,
             do: %{week: Metrics.monday_of(week)},
             else: %{last_weeks: @reports_window_weeks}
           ),
         count: length(items),
         note:
           "service_date nil = unknown or several services; received_at is when it was sent, not the service. No text is not evidence of no pastoral work; attendance numbers remain available.",
         reports: items
       }}
    end
  end

  defp week_range(monday, tz) do
    at = &(&1 |> DateTime.new!(~T[00:00:00], tz) |> DateTime.shift_zone!("Etc/UTC"))
    {at.(monday), at.(Date.add(monday, 7))}
  end

  defp report_period(q, _id, nil, since), do: Ash.Query.filter(q, received_at >= ^since)

  defp report_period(q, id, week, _since) do
    monday = Metrics.monday_of(week)
    sunday = Date.add(monday, 6)

    Ash.Query.filter(
      q,
      exists(records, campus_cm_id == ^id and date >= ^monday and date <= ^sunday)
    )
  end

  defp service_date(report, campus_id) do
    case report.records
         |> Enum.filter(&(&1.campus_cm_id == campus_id))
         |> Enum.map(& &1.date)
         |> Enum.uniq() do
      [d] -> d
      _ -> nil
    end
  end

  # Notes typed in CM (or published from here). One that repeats a stored report's words is skipped.
  defp cm_notes(nil, _campus_id, _range, _reports, _tz), do: []

  defp cm_notes(org, campus_id, {from, to}, reports, tz) do
    texts = Enum.map(reports, &String.trim(&1.text))

    CmNote
    |> Ash.Query.filter(
      organization_id == ^org.id and campus_cm_id == ^campus_id and service_at >= ^from
    )
    |> then(&if(to, do: Ash.Query.filter(&1, service_at < ^to), else: &1))
    |> Ash.read!(authorize?: false)
    |> Enum.reject(fn n -> Enum.any?(texts, &(&1 != "" and String.contains?(n.text, &1))) end)
    |> Enum.map(
      &%{
        source: "church_metrics_note",
        service_date: &1.service_at |> DateTime.shift_zone!(tz) |> DateTime.to_date(),
        received_at: &1.service_at,
        leader_name: nil,
        text: &1.text,
        kind: "texto_de_terceros"
      }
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

  # `nil` = attendance. Matches the name or a synonym, ignoring case; inactive and parent
  # categories are valid because they may hold records. An ambiguous name is an error.
  defp resolve_category(_ctx, c) when c in [nil, ""], do: {:ok, nil}

  defp resolve_category(ctx, name) do
    wanted = String.downcase(String.trim(name))
    named = fn c, names -> Enum.any?(names.(c), &(String.downcase(&1) == wanted)) end

    # A canonical name outranks another category's synonym.
    matches =
      case Enum.filter(ctx.cats, &named.(&1, fn c -> [c.name] end)) do
        [] -> Enum.filter(ctx.cats, &named.(&1, fn c -> c.synonyms || [] end))
        canonical -> canonical
      end

    case matches do
      [cat] ->
        {:ok, cat}

      [] ->
        if ctx.org, do: Learning.unrecognized(ctx.org, name)
        {:error, invalid(:category, "Category not found. Available: " <> names(ctx.cats))}

      many ->
        {:error,
         invalid(
           :category,
           "Ambiguous category; it matches: " <> names(many) <> ". Use one exactly."
         )}
    end
  end

  defp names(cats), do: Enum.map_join(cats, ", ", & &1.name)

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
        :reason,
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
