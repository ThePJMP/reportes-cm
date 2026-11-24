defmodule ReportesCm.Assistant.Queries do
  @moduledoc """
  Lecturas acotadas para las herramientas del asistente. Todas filtran por `Scope`:
  un campus fuera del alcance del actor es indistinguible de uno que no existe.
  """
  require Ash.Query

  alias ReportesCm.{Metrics, Reports.CmRecord}
  alias ReportesCm.Assistant.Scope
  alias ReportesCm.Reports.Report
  alias ReportesCm.Setup.{Campus, Category, Leader, Organization}

  @window_weeks 40
  @max_series 26
  @not_found "Campus no encontrado o sin acceso"

  def network_status(actor, week) do
    ctx = context(actor, week)
    net = Metrics.network(ctx.weeks, ctx.monday)

    {:ok,
     %{
       monday: ctx.monday,
       sin_datos: net.captured == [],
       captured: Enum.map(net.captured, &ctx.names[&1]),
       totals: Map.take(net.totals, [:asistencia, :supervision]),
       previous_total: net.previous_total,
       campuses: for({id, m} <- net.campuses, do: summary(ctx.names[id], m))
     }}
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
        |> Enum.take(min(weeks, @max_series))
        |> Enum.map(&%{monday: &1.monday, asistencia: Metrics.value(&1, key)})

      {:ok, %{campus: ctx.names[id], category: category, weeks: series}}
    end
  end

  @max_reports 10
  @reports_window_weeks 8

  # Texto crudo de líderes: solo campus visibles, sin chat ids ni teléfonos, marcado como dato de terceros.
  def recent_reports(actor, name, limit) do
    ctx = context(actor, nil)

    with {:ok, id} <- find(ctx, name) do
      since = DateTime.add(DateTime.utc_now(), -7 * @reports_window_weeks, :day)

      # Un reporte que también cubre un campus fuera del alcance no se muestra: su texto sería ajeno.
      hidden = hidden_campus_ids(ctx)

      reports =
        Report
        |> Ash.Query.filter(received_at >= ^since and exists(records, campus_cm_id == ^id))
        |> Ash.Query.filter(not exists(records, campus_cm_id in ^hidden))
        |> Ash.Query.sort(received_at: :desc)
        |> Ash.Query.limit(min(limit, @max_reports))
        |> Ash.read!(authorize?: false)

      names = leader_names(Enum.map(reports, & &1.chat_id))

      {:ok,
       %{
         campus: ctx.names[id],
         reports:
           for r <- reports do
             %{
               received_at: r.received_at,
               leader_name: names[r.chat_id],
               text: r.text,
               kind: "texto_de_terceros"
             }
           end
       }}
    end
  end

  defp hidden_campus_ids(ctx), do: ctx.all_ids -- Map.keys(ctx.names)

  defp leader_names(chats) do
    Leader
    |> Ash.Query.filter(fragment("? && ?", chat_ids, ^chats))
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

  # Error que `ash_ai` serializa para el modelo (un string suelto llega como UnknownError genérico).
  defp invalid(field, message),
    do: Ash.Error.Action.InvalidArgument.exception(field: field, message: message)

  defp series_key(_ctx, nil), do: {:ok, :asistencia}
  defp series_key(_ctx, ""), do: {:ok, :asistencia}

  defp series_key(ctx, name) do
    case Enum.find(ctx.cats, &(String.downcase(&1.name) == String.downcase(name))) do
      nil -> {:error, invalid(:category, "Categoría no encontrada")}
      cat -> {:ok, cat.cm_id}
    end
  end

  defp find(ctx, name) do
    wanted = name |> String.trim() |> String.downcase()

    match =
      Enum.find(ctx.campuses, fn c ->
        Enum.any?([c.name | c.aliases], &(String.downcase(&1) == wanted))
      end)

    if match, do: {:ok, match.cm_id}, else: {:error, invalid(:campus, @not_found)}
  end

  defp summary(name, m) do
    m
    |> Map.take([:health, :current, :change, :avg_diff_pct, :weeks, :monday])
    |> Map.put(:name, name)
  end

  # Todo lo que las acciones leen: campus visibles, categorías y semanas (ventana acotada).
  defp context(actor, week) do
    org = Organization |> Ash.read!(authorize?: false) |> List.first()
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
      monday: monday,
      campuses: campuses,
      all_ids: Enum.map(all, & &1.cm_id),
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
