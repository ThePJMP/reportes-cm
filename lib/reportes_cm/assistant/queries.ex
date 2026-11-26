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

  def network_status(actor, week, category \\ nil) do
    ctx = context(actor, week)
    net = Metrics.network(ctx.weeks, ctx.monday)

    with {:ok, key} <- series_key(ctx, category) do
      {:ok,
       %{
         monday: ctx.monday,
         sin_datos: net.captured == [],
         captured: Enum.map(net.captured, &ctx.names[&1]),
         totals: Map.take(net.totals, [:asistencia]),
         previous_total: net.previous_total,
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
    Map.put(summary, :category_value, week && Metrics.value(week, key))
  end

  defp put_value(summary, _ctx, _id, _key), do: summary

  # Network-wide sum of one category for the week (per-campus values are only in `weekly_series`).
  defp put_category(res, _ctx, c, _key) when c in [nil, ""], do: res

  defp put_category(res, ctx, category, key) do
    all = ctx.weeks |> Map.values() |> List.flatten()

    sum = fn monday ->
      all |> Enum.filter(&(&1.monday == monday)) |> Enum.sum_by(&Metrics.value(&1, key))
    end

    Map.put(res, :category_total, %{
      category: category,
      total: sum.(ctx.monday),
      previous_total: sum.(Date.add(ctx.monday, -7))
    })
  end

  def campus_health(actor, name) do
    ctx = context(actor, nil)

    with {:ok, id} <- find(ctx, name) do
      {:ok,
       Map.put(
         summary(ctx.names[id], Metrics.campus(Map.get(ctx.weeks, id, []))),
         :campus,
         ctx.names[id]
       )}
    end
  end

  def weekly_series(actor, name, weeks, category) do
    ctx = context(actor, nil)

    with {:ok, id} <- find(ctx, name),
         {:ok, key} <- series_key(ctx, category) do
      series =
        ctx.weeks
        |> Map.get(id, [])
        # Weeks without attendance (money/independent categories only) are not attendance rows.
        |> Enum.filter(&(key != :asistencia or &1.captured))
        |> Enum.take(min(weeks, @max_series))
        |> Enum.map(&%{monday: &1.monday, asistencia: Metrics.value(&1, key)})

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

  defp summary(name, m) do
    m
    |> Map.take([:health, :current, :change, :avg_diff_pct, :weeks, :monday])
    |> Map.put(:name, name)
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
      monday: week || last_complete_week("Etc/UTC"),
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
    monday = week || last_complete_week(org.timezone)

    all = Campus |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)

    campuses =
      Enum.filter(all, &(&1.active and (visible == :all or &1.cm_id in visible)))

    ids = Enum.map(campuses, & &1.cm_id)

    cats =
      Category |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)

    from = DateTime.new!(Date.add(monday, -7 * @window_weeks), ~T[00:00:00])
    to = DateTime.new!(Date.add(monday, 7), ~T[00:00:00])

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

  defp last_complete_week(tz) do
    noon = DateTime.new!(Date.utc_today(), ~T[12:00:00], tz) |> DateTime.shift_zone!("Etc/UTC")
    Date.add(Metrics.monday(noon, tz), -7)
  end
end
