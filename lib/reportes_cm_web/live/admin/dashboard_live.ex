defmodule ReportesCmWeb.Admin.DashboardLive do
  @moduledoc """
  Admin overview. Always: last week's network status from the Church Metrics mirror.
  With WhatsApp on, also what needs action and the recent bot reports.
  """
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_workspace}

  alias ReportesCm.AdminSummary
  alias ReportesCm.Overview
  alias ReportesCm.Assistant.Queries
  alias ReportesCm.Reports.Workers.SyncHistory

  @impl true
  def mount(_params, _session, socket) do
    %{week: week, recent: recent} = AdminSummary.activity()
    {net, missing} = network(socket.assigns.current_user)

    {:ok,
     assign(socket,
       week: week,
       recent: recent,
       counts: socket.assigns.nav_counts,
       net: net,
       missing: missing,
       ov: if(!net.sin_datos, do: Overview.build(net, missing)),
       trend: if(!net.sin_datos, do: trend(socket.assigns.current_user)),
       no_totals?: no_totals?(),
       demo?: ReportesCm.Demo.Mode.enabled?(),
       org_name: org_name(),
       questions: suggested_questions(),
       history: SyncHistory.status()
     )}
  end

  @impl true
  def handle_event("retry_history", _, socket) do
    Oban.insert!(SyncHistory.new(%{}))
    {:noreply, assign(socket, :history, SyncHistory.status())}
  end

  # Without any category counting toward the total, every attendance figure is 0 and misleading.
  defp no_totals? do
    ReportesCm.Setup.Organization |> Ash.count!(authorize?: false) > 0 and
      not Enum.any?(
        Ash.read!(ReportesCm.Setup.Category, authorize?: false),
        &(&1.active and &1.metric in [:suma, :total])
      )
  end

  @chart %{w: 720, h: 285, left: 52, right: 16, top: 16, bottom: 66}

  # Chart geometry for the 12-week network series (`Queries.network_trend/1`, unchanged logic).
  # Two series on one scale: `recorded_total` (whatever was recorded; moves with who reported) and
  # `comparable_total` (fixed cohort, only weeks where every cohort campus recorded). A missing value
  # is never drawn as zero nor interpolated: a gap breaks the line.
  defp trend(user) do
    t = Queries.network_trend(user)
    c = @chart

    plotted =
      for w <- t.weeks, v <- [w.comparable_total, w.recorded_total], v != nil, do: v

    {lo, hi} = if plotted == [], do: {0, 1}, else: Enum.min_max(plotted)
    pad = max(round((hi - lo) * 0.15), 1)
    {ymin, ymax} = {max(lo - pad, 0), hi + pad}
    plot_w = c.w - c.left - c.right
    plot_h = c.h - c.top - c.bottom
    step = plot_w / max(length(t.weeks) - 1, 1)
    y = fn v -> Float.round(c.top + (ymax - v) / max(ymax - ymin, 1) * plot_h, 1) end

    points =
      t.weeks
      |> Enum.with_index()
      |> Enum.map(fn {w, i} ->
        Map.merge(w, %{
          x: Float.round(c.left + i * step, 1),
          y: w.comparable_total && y.(w.comparable_total),
          rec_y: w.recorded_total && y.(w.recorded_total),
          partial?: w.comparable_total == nil,
          coverage: if(t.campuses > 0, do: round(w.covered / t.campuses * 100), else: 0)
        })
      end)

    # One polyline per run of consecutive plotted weeks: a gap breaks the line.
    runs = fn key ->
      points
      |> Enum.chunk_by(&(Map.fetch!(&1, key) == nil))
      |> Enum.reject(&(Map.fetch!(hd(&1), key) == nil))
      |> Enum.map(fn run -> Enum.map_join(run, " ", &"#{&1.x},#{Map.fetch!(&1, key)}") end)
    end

    ticks =
      for f <- [0, 0.5, 1] do
        v = round(ymin + (ymax - ymin) * f)
        %{label: v, y: y.(v)}
      end

    %{
      campuses: t.campuses,
      points: points,
      segments: runs.(:y),
      recorded_segments: runs.(:rec_y),
      ticks: ticks,
      base_y: c.h - c.bottom,
      left: c.left,
      step: step,
      right: c.w - c.right,
      incomplete: Enum.count(points, & &1.partial?),
      shown?:
        Enum.count(points, &(not &1.partial?)) >= 2 or
          Enum.count(points, &(&1.recorded_total != nil)) >= 2
    }
  end

  defp week_tip(p, cohort) do
    recorded =
      if p.recorded_total,
        do: gettext("recorded %{n} (%{c} campuses)", n: p.recorded_total, c: p.recorded_campuses),
        else: gettext("nothing recorded")

    comparable =
      if p.comparable_total,
        do: gettext("comparable %{n}", n: p.comparable_total),
        else: gettext("comparable: incomplete")

    gettext("Week of %{date}: %{recorded}; %{comparable}; cohort coverage %{c} of %{all}",
      date: p.monday,
      recorded: recorded,
      comparable: comparable,
      c: p.covered,
      all: cohort
    )
  end

  defp short_date(d), do: Calendar.strftime(d, "%b %-d")

  defp org_name do
    case Ash.read!(ReportesCm.Setup.Organization, authorize?: false) do
      [org | _] -> org.name
      [] -> "CM AIde"
    end
  end

  # Entry points into the assistant; plain questions, no computed claims.
  defp suggested_questions do
    [
      {gettext("Needs follow-up"), gettext("Which campuses need pastoral follow-up this week?")},
      {gettext("Celebrate progress"), gettext("What progress should we celebrate this week?")},
      {gettext("12-week trend"),
       gettext("How has network attendance changed over the last 12 weeks?")},
      {gettext("Missing records"), gettext("Which campuses have no attendance record this week?")}
    ]
  end

  # Whole numbers without decimals; zero is neutral (no sign).
  defp signed(n) when n == 0, do: "0"
  defp signed(n), do: "#{if n > 0, do: "+"}#{fmt(n)}"

  defp fmt(n) when is_float(n), do: if(n == Float.round(n), do: trunc(n), else: Float.round(n, 1))
  defp fmt(n), do: n

  defp coverage_pct(%{reported: r, missing: m}) when r + m > 0, do: round(r / (r + m) * 100)
  defp coverage_pct(_), do: 0

  defp names(list) when length(list) <= 6, do: Enum.join(list, ", ")

  defp names(list),
    do:
      Enum.join(Enum.take(list, 6), ", ") <> " " <> gettext("and %{n} more", n: length(list) - 6)

  # Before the wizard creates the organization there is nothing to read (the queries need it).
  defp network(user) do
    if Ash.count!(ReportesCm.Setup.Organization, authorize?: false) == 0 do
      {%{
         monday: Date.utc_today(),
         sin_datos: true,
         captured: [],
         totals: %{},
         previous_total: nil
       }, []}
    else
      {:ok, net} = Queries.network_status(user, nil)
      {:ok, missing} = Queries.missing_reports(user, nil)
      {net, missing.campuses}
    end
  end

  @statuses %{
    received: {gettext_noop("Received"), "badge-ghost"},
    held: {gettext_noop("Unauthorized"), "badge-ghost"},
    needs_confirmation: {gettext_noop("Awaiting confirmation"), "badge-warning"},
    parsed: {gettext_noop("Processed"), "badge-info"},
    posted: {gettext_noop("Posted"), "badge-success"},
    needs_review: {gettext_noop("Needs review"), "badge-warning"},
    ignored: {gettext_noop("Ignored"), "badge-ghost"},
    failed: {gettext_noop("Failed"), "badge-error"}
  }

  defp status({s, _}), do: Map.fetch!(@statuses, s.status)

  defp snippet(text),
    do: text |> String.split("\n", trim: true) |> List.first() |> String.slice(0, 80)

  defp ago(at) do
    mins = DateTime.diff(DateTime.utc_now(), at, :minute)

    cond do
      mins < 1 -> gettext("now")
      mins < 60 -> gettext("%{n} min ago", n: mins)
      mins < 60 * 24 -> gettext("%{n} h ago", n: div(mins, 60))
      true -> gettext("%{n} d ago", n: div(mins, 60 * 24))
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} active={:dashboard} counts={@counts} wide>
      <header id="dashboard-header" class="flex flex-wrap items-baseline justify-between gap-3">
        <h1 class="font-serif text-3xl font-medium tracking-tight">{gettext("Overview")}</h1>
        <p id="reporting-period" class="text-sm text-base-content/70">
          {@org_name} · {gettext("Reporting period")}: {short_date(@net.monday)} – {short_date(
            Date.add(@net.monday, 6)
          )}
        </p>
      </header>

      <section
        :if={@no_totals? and !@demo?}
        id="setup-warning"
        class="rounded-xl border border-warning/40 bg-warning/10 px-4 py-3 text-sm"
      >
        <.link navigate={~p"/admin/config"} class="flex items-center gap-2 font-medium">
          <.icon name="hero-exclamation-triangle" class="size-5 text-warning" />
          {gettext("Choose which categories make up the total to see attendance.")}
          <.icon name="hero-chevron-right" class="ml-auto size-4 text-base-content/40" />
        </.link>
      </section>

      <section
        :if={match?({:failed, _}, @history) and !@demo?}
        id="history-failed"
        class="rounded-xl border border-warning/40 bg-warning/10 px-4 py-3 text-sm"
      >
        <p class="flex items-center gap-2 font-medium">
          <.icon name="hero-exclamation-triangle" class="size-5 text-warning" />
          {gettext("Could not import past reports. It will retry tonight.")}
        </p>
        <p class="mt-1 text-base-content/70">{elem(@history, 1)}</p>
        <button type="button" id="retry-history" phx-click="retry_history" class="btn btn-xs mt-2">
          {gettext("Retry")}
        </button>
      </section>

      <section id="ask-assistant" aria-labelledby="ask-title" class="space-y-2.5">
        <h2 id="ask-title" class="sr-only">{gettext("Ask CM AIde")}</h2>
        <form
          action={~p"/assistant"}
          method="get"
          class="flex items-center gap-3 rounded-2xl border-[1.5px] border-primary bg-base-100 py-2.5 pl-4 pr-2.5"
        >
          <label for="ask-input" class="sr-only">{gettext("Your question")}</label>
          <input
            id="ask-input"
            name="q"
            type="text"
            maxlength="300"
            placeholder={gettext("Ask about your campuses…")}
            class="min-w-0 flex-1 border-0 bg-transparent font-serif text-lg placeholder:text-base-content/70 focus:outline-none"
          />
          <button
            type="submit"
            class="rounded-[10px] bg-primary px-[18px] py-2 text-sm font-semibold text-white transition hover:brightness-110 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
          >
            {gettext("Ask")}
          </button>
        </form>
        <ul id="suggested-questions" class="flex flex-wrap gap-2">
          <li :for={{{label, q}, i} <- Enum.with_index(@questions)}>
            <.link
              id={"suggested-#{i}"}
              title={q}
              navigate={~p"/assistant?#{[q: q]}"}
              class="block rounded-full border border-base-300 bg-base-100 px-3 py-0.5 text-[13px] text-base-content/70 transition hover:border-primary hover:text-primary"
            >
              {label}
            </.link>
          </li>
        </ul>
      </section>

      <section id="network" aria-label={gettext("Key indicators")}>
        <p :if={@net.sin_datos} id="network-empty" class="text-sm text-base-content/70">
          {gettext("No data for this week yet. It syncs from Church Metrics every day.")}
        </p>
        <dl :if={!@net.sin_datos} class="grid grid-cols-3 gap-2 sm:gap-3">
          <div class="min-w-0 space-y-1 rounded-xl border border-base-300 bg-base-100 px-3 py-3 sm:px-4">
            <dt class="text-xs text-base-content/70 sm:text-sm">{gettext("Attendance")}</dt>
            <dd id="network-total" class="font-serif text-2xl font-medium tabular-nums sm:text-3xl">
              {fmt(@net.totals[:asistencia]) || "—"}
            </dd>
            <dd class="text-[11px] leading-tight text-base-content/70">
              {gettext("Recorded counts, not unique people")}
            </dd>
          </div>
          <div class="min-w-0 space-y-1 rounded-xl border border-base-300 bg-base-100 px-3 py-3 sm:px-4">
            <dt class="text-xs text-base-content/70 sm:text-sm">{gettext("Weekly change")}</dt>
            <dd id="network-delta-block">
              <span
                :if={@ov.headline.delta_pct}
                id="network-delta"
                class={[
                  "font-serif text-2xl font-medium tabular-nums sm:text-3xl",
                  cond do
                    @ov.headline.delta_pct == 0 -> "text-base-content"
                    @ov.headline.delta_pct > 0 -> "text-success"
                    true -> "text-warning"
                  end
                ]}
              >
                {signed(@ov.headline.delta_pct)}%
              </span>
              <span :if={!@ov.headline.delta_pct} class="text-sm text-base-content/70">—</span>
              <span class="mt-1 block text-[11px] leading-tight text-base-content/70">
                <%= if @ov.headline.delta_pct do %>
                  {gettext("Like-for-like: %{n} campuses reporting both weeks",
                    n: @ov.headline.compared
                  )}
                <% else %>
                  {gettext("Not enough comparable records")}
                <% end %>
              </span>
            </dd>
          </div>
          <div class="min-w-0 space-y-1 rounded-xl border border-base-300 bg-base-100 px-3 py-3 sm:px-4">
            <dt class="text-xs text-base-content/70 sm:text-sm">{gettext("Coverage")}</dt>
            <dd id="network-captured" class="font-serif text-2xl font-medium tabular-nums sm:text-3xl">
              {@ov.headline.reported}<span class="text-base font-normal text-base-content/70"> / {@ov.headline.reported +
                @ov.headline.missing}</span>
            </dd>
            <dd
              id="coverage-bar"
              role="progressbar"
              aria-valuemin="0"
              aria-valuemax="100"
              aria-valuenow={coverage_pct(@ov.headline)}
              aria-label={gettext("Campuses with numbers")}
              class="h-1.5 overflow-hidden rounded-full bg-base-300"
            >
              <div
                class="h-full rounded-full bg-primary"
                style={"width: #{coverage_pct(@ov.headline)}%"}
              >
              </div>
            </dd>
            <dd class="text-[11px] leading-tight text-base-content/70">
              {gettext("Campuses with numbers")}
            </dd>
          </div>
        </dl>
      </section>

      <div class="grid gap-4 lg:grid-cols-[1.25fr_1fr] lg:items-start">
        <section
          :if={@trend && @trend.shown?}
          id="network-trend"
          class="rounded-xl border border-base-300 bg-base-100"
        >
          <h2 class="border-b border-base-300 px-5 py-3 text-sm font-semibold">
            {gettext("Last 12 weeks")}
          </h2>
          <div class="px-5 py-4">
            <svg
              viewBox="0 0 720 285"
              class="w-full text-primary"
              role="img"
              aria-label={gettext("Network attendance over the last 12 weeks")}
            >
              <g :for={t <- @trend.ticks}>
                <line
                  x1={@trend.left}
                  x2={@trend.right}
                  y1={t.y}
                  y2={t.y}
                  class="stroke-base-300"
                  stroke-width="1"
                />
                <text
                  x={@trend.left - 8}
                  y={t.y + 4}
                  text-anchor="end"
                  class="fill-base-content/70 text-[11px]"
                >
                  {t.label}
                </text>
              </g>
              <%!-- Recorded attendance: muted, moves with who reported --%>
              <polyline
                :for={seg <- @trend.recorded_segments}
                fill="none"
                stroke="currentColor"
                class="text-base-content/40"
                stroke-width="1.75"
                stroke-linejoin="round"
                stroke-linecap="round"
                points={seg}
              />
              <%!-- Comparable attendance: the fixed cohort, only complete weeks --%>
              <polyline
                :for={seg <- @trend.segments}
                fill="none"
                stroke="currentColor"
                stroke-width="2.5"
                stroke-linejoin="round"
                stroke-linecap="round"
                points={seg}
              />
              <text
                x="2"
                y={@trend.base_y + 38}
                text-anchor="start"
                class="fill-base-content/70 text-[10px]"
              >
                {gettext("Coverage")}
              </text>
              <%= for {p, i} <- Enum.with_index(@trend.points) do %>
                <circle
                  :if={p.rec_y}
                  cx={p.x}
                  cy={p.rec_y}
                  r="2.5"
                  class="fill-base-content/40"
                />
                <circle :if={!p.partial?} cx={p.x} cy={p.y} r="4" class="fill-current" />
                <%!-- Subtle gap marker: the comparable value is missing, never zero --%>
                <circle
                  :if={p.partial?}
                  cx={p.x}
                  cy={@trend.base_y - 5}
                  r="2"
                  class="fill-none stroke-base-content/40"
                  stroke-width="1.25"
                />
                <%!-- Weekly cohort coverage --%>
                <rect
                  x={p.x - 9}
                  y={@trend.base_y + 30}
                  width="18"
                  height="8"
                  rx="2"
                  class="fill-base-300"
                />
                <rect
                  x={p.x - 9}
                  y={@trend.base_y + 30}
                  width={18 * p.coverage / 100}
                  height="8"
                  rx="2"
                  class="fill-current"
                />
                <text
                  :if={rem(i, 2) == 0}
                  x={p.x}
                  y={@trend.base_y + 18}
                  text-anchor="middle"
                  class="fill-base-content/70 text-[11px]"
                >
                  {short_date(p.monday)}
                </text>
                <%!-- Hover/tap target with exact values and coverage --%>
                <rect
                  x={p.x - @trend.step / 2}
                  y="0"
                  width={@trend.step}
                  height="285"
                  fill="transparent"
                >
                  <title>{week_tip(p, @trend.campuses)}</title>
                </rect>
              <% end %>
              <line
                x1={@trend.left}
                x2={@trend.right}
                y1={@trend.base_y}
                y2={@trend.base_y}
                class="stroke-base-content/30"
                stroke-width="1"
              />
            </svg>
            <ul
              id="trend-legend"
              class="mt-2 flex flex-wrap gap-x-5 gap-y-1 text-xs text-base-content/70"
            >
              <li class="flex items-center gap-1.5">
                <span class="inline-block h-0.5 w-4 rounded bg-primary"></span>
                {gettext("Comparable: same %{n} campuses, complete weeks only", n: @trend.campuses)}
              </li>
              <li class="flex items-center gap-1.5">
                <span class="inline-block h-0.5 w-4 rounded bg-base-content/40"></span>
                {gettext("Recorded: whatever was reported")}
              </li>
              <li :if={@trend.incomplete > 0} class="flex items-center gap-1.5">
                <span class="inline-block size-2 rounded-full border border-base-content/40"></span>
                {gettext("Missing comparable week")}
              </li>
            </ul>
            <p class="mt-1 text-xs text-base-content/70">
              {gettext(
                "Recorded totals rise and fall with how many campuses reported; read growth or decline from the comparable line. Bars below show cohort coverage per week."
              )}
            </p>
            <table class="sr-only" id="network-trend-table">
              <tr :for={p <- @trend.points}>
                <th>{p.monday}</th>
                <td>{p.comparable_total || gettext("incomplete")}</td>
                <td>{p.covered}/{@trend.campuses}</td>
              </tr>
            </table>
          </div>
        </section>

        <div :if={!@net.sin_datos} class="space-y-4">
          <section id="accompany" class="rounded-xl border border-base-300 bg-base-100">
            <h2 class="border-b border-base-300 px-5 py-3 text-sm font-semibold">
              {gettext("Opportunities for pastoral follow-up")}
            </h2>
            <p class="px-5 pt-3 text-xs text-base-content/70">
              {gettext(
                "Statistical signals on recorded attendance. They say nothing about spiritual health."
              )}
            </p>
            <p :if={@ov.accompany == []} class="px-5 py-4 text-sm text-base-content/70">
              {gettext("No campus is below its own recent average this week.")}
            </p>
            <ul class="divide-y divide-base-300">
              <li :for={c <- @ov.accompany} class="flex items-center gap-3 px-5 py-3 text-sm">
                <span class="h-9 w-1 shrink-0 rounded-full bg-warning" aria-hidden="true"></span>
                <div class="min-w-0 flex-1">
                  <.link
                    navigate={~p"/admin/campuses/#{c.name}"}
                    class="block truncate font-medium hover:text-primary"
                  >{c.name}</.link>
                  <p class="text-xs text-base-content/70 tabular-nums">
                    {gettext("%{n} recorded", n: fmt(c[:current]))}
                    <span :if={c[:change]}>
                      · {gettext("%{n} vs the previous record", n: signed(c.change.diff))}
                    </span>
                  </p>
                </div>
                <span
                  :if={c[:avg_diff_pct]}
                  class="shrink-0 rounded-full bg-warning/15 px-2 py-0.5 text-xs font-semibold tabular-nums text-base-content"
                >
                  {gettext("%{pct}% vs avg", pct: signed(c.avg_diff_pct))}
                </span>
              </li>
            </ul>
            <p
              :if={@ov.accompany_total > length(@ov.accompany)}
              class="border-t border-base-300 px-5 py-2 text-xs text-base-content/70"
            >
              {gettext("Showing %{n} of %{total}; ask CM AIde for the rest.",
                n: length(@ov.accompany),
                total: @ov.accompany_total
              )}
            </p>
          </section>

          <div class="space-y-4">
            <section id="celebrate" class="rounded-xl border border-base-300 bg-base-100">
              <h2 class="border-b border-base-300 px-5 py-3 text-sm font-semibold">
                {gettext("To celebrate")}
              </h2>
              <p :if={@ov.celebrate == []} class="px-5 py-4 text-sm text-base-content/70">
                {gettext("No clear growth to report this week.")}
              </p>
              <ul class="divide-y divide-base-300">
                <li :for={c <- @ov.celebrate} class="flex items-center gap-3 px-5 py-3 text-sm">
                  <.icon name="hero-arrow-trending-up" class="size-5 text-success" />
                  <.link
                    navigate={~p"/admin/campuses/#{c.name}"}
                    class="flex-1 truncate hover:text-primary"
                  >{c.name}</.link>
                  <span class="text-base-content/70 tabular-nums">
                    {gettext("+%{n}", n: fmt(c.change.diff))}
                  </span>
                </li>
              </ul>
            </section>

            <section
              id="network-notes"
              class="space-y-2 rounded-xl border border-base-300 bg-base-100 px-5 py-4 text-sm"
            >
              <h2 class="text-sm font-semibold">{gettext("Data completeness")}</h2>
              <p :if={@ov.missing == [] and @ov.few_data == 0} class="text-base-content/70">
                {gettext("Every campus has a record and enough history.")}
              </p>
              <p :if={@ov.missing != []} id="network-missing" class="text-base-content/70">
                {gettext("No attendance record this week")}: {names(@ov.missing)}
              </p>
              <p :if={@ov.few_data > 0} id="network-few-data" class="text-base-content/70">
                {gettext("%{n} campus(es) do not have enough weeks yet to judge a trend.",
                  n: @ov.few_data
                )}
              </p>
            </section>
          </div>
        </div>
      </div>

      <section
        :if={@counts.whatsapp and !@demo?}
        id="attention"
        class="overflow-hidden rounded-xl border border-base-300 bg-base-100"
      >
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">
          {gettext("Needs attention")}
        </h2>
        <ul class="divide-y divide-base-300">
          <li :if={@counts.leaders > 0}>
            <.link
              id="attention-leaders"
              navigate={~p"/admin/leaders"}
              class="flex items-center gap-3 px-4 py-3 text-sm transition hover:bg-base-200"
            >
              <.icon name="hero-user-plus" class="size-5 text-warning" />
              <span class="flex-1">
                {gettext("%{n} leader(s) awaiting authorization", n: @counts.leaders)}
              </span>
              <.icon name="hero-chevron-right" class="size-4 text-base-content/40" />
            </.link>
          </li>
          <li :if={@counts.review > 0}>
            <.link
              id="attention-review"
              navigate={~p"/admin/review"}
              class="flex items-center gap-3 px-4 py-3 text-sm transition hover:bg-base-200"
            >
              <.icon name="hero-inbox" class="size-5 text-warning" />
              <span class="flex-1">
                {gettext("%{n} report(s) to review", n: @counts.review)}<span :if={@counts.failed > 0}>{gettext(
                  "(%{n} failed)",
                  n: @counts.failed
                )}</span>
              </span>
              <.icon name="hero-chevron-right" class="size-4 text-base-content/40" />
            </.link>
          </li>
          <li
            :if={@counts.leaders == 0 and @counts.review == 0}
            id="attention-empty"
            class="flex items-center gap-3 px-4 py-4 text-sm text-base-content/70"
          >
            <.icon name="hero-check-circle" class="size-5 text-success" /> {gettext("All caught up.")}
          </li>
        </ul>
      </section>

      <section
        :if={@counts.whatsapp and !@demo?}
        id="recent"
        class="overflow-hidden rounded-xl border border-base-300 bg-base-100"
      >
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">
          {gettext("Recent reports")}
        </h2>
        <p :if={@recent == []} id="recent-empty" class="px-4 py-6 text-sm text-base-content/70">
          {gettext(
            "No reports yet. When an authorized leader messages the bot, it will show up here."
          )}
        </p>
        <ul class="divide-y divide-base-300">
          <li
            :for={{r, name} = row <- @recent}
            id={"recent-#{r.id}"}
            class="flex items-center gap-3 px-4 py-3"
          >
            <div class="min-w-0 flex-1">
              <p class="truncate text-sm font-medium">{snippet(r.text)}</p>
              <p class="text-xs text-base-content/70">{name || r.chat_id} · {ago(r.received_at)}</p>
              <p
                :for={note <- notes(r)}
                id={"note-#{r.id}"}
                class="truncate text-xs italic text-base-content/70"
              >
                {note}
              </p>
            </div>
            <span class={["badge badge-sm", elem(status(row), 1)]}>{Gettext.gettext(
              ReportesCmWeb.Gettext,
              elem(status(row), 0)
            )}</span>
          </li>
        </ul>
      </section>
    </Layouts.app>
    """
  end

  # Leader notes (from the template or Claude), if any.
  defp notes(%{extraction: %{"groups" => groups}}),
    do: for(%{"notes" => n} when is_binary(n) <- groups, do: n)

  defp notes(_), do: []
end
