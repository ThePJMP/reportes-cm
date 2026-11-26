defmodule ReportesCmWeb.Admin.DashboardLive do
  @moduledoc """
  Admin overview. Always: last week's network status from the Church Metrics mirror.
  With WhatsApp on, also what needs action and the recent bot reports.
  """
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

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

  # Points of the 12-week line in a 600x120 box (y from the lowest to the highest total).
  defp trend(user) do
    t = Queries.network_trend(user)
    totals = Enum.map(t.weeks, & &1.total)
    {lo, hi} = Enum.min_max(totals)
    span = max(hi - lo, 1)
    step = 560 / max(length(t.weeks) - 1, 1)

    points =
      t.weeks
      |> Enum.with_index()
      |> Enum.map(fn {w, i} ->
        Map.merge(w, %{
          x: Float.round(20 + i * step, 1),
          y: Float.round(100 - (w.total - lo) / span * 80, 1),
          partial?: w.covered < t.campuses
        })
      end)

    %{campuses: t.campuses, points: points, shown?: Enum.count(points, &(&1.covered > 0)) >= 2}
  end

  defp signed(n), do: "#{if n >= 0, do: "+"}#{Float.round(n * 1.0, 1)}"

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
    <Layouts.app
      flash={@flash}
      active={:dashboard}
      counts={@counts}
      title={gettext("Overview")}
      subtitle={
        if @counts.whatsapp,
          do: gettext("%{n} report(s) in the last 7 days", n: @week),
          else: gettext("Week of %{date}", date: @net.monday)
      }
    >
      <section
        :if={@no_totals?}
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
        :if={match?({:failed, _}, @history)}
        id="history-failed"
        class="rounded-xl border border-warning/40 bg-warning/10 px-4 py-3 text-sm"
      >
        <p class="flex items-center gap-2 font-medium">
          <.icon name="hero-exclamation-triangle" class="size-5 text-warning" />
          {gettext("Could not import past reports. It will retry tonight.")}
        </p>
        <p class="mt-1 text-base-content/60">{elem(@history, 1)}</p>
        <button type="button" id="retry-history" phx-click="retry_history" class="btn btn-xs mt-2">
          {gettext("Retry")}
        </button>
      </section>

      <section id="network" class="overflow-hidden rounded-xl border border-base-300 bg-base-100">
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">
          {gettext("Network, last complete week")}
        </h2>
        <p :if={@net.sin_datos} id="network-empty" class="px-4 py-6 text-sm text-base-content/60">
          {gettext("No data for this week yet. It syncs from Church Metrics every day.")}
        </p>
        <div :if={!@net.sin_datos} class="space-y-1 px-4 py-4">
          <p id="network-total" class="text-3xl font-semibold tabular-nums">
            {@ov.headline.total}
            <span class="text-base font-normal text-base-content/60">{gettext("people")}</span>
          </p>
          <p
            :if={@ov.headline.delta_pct}
            id="network-delta"
            class={[
              "text-sm",
              if(@ov.headline.delta >= 0, do: "text-success", else: "text-warning")
            ]}
          >
            {gettext("%{pct}% vs the previous week", pct: signed(@ov.headline.delta_pct))}
            <span class="text-base-content/60">
              · {gettext("campuses that reported both weeks: %{n}", n: @ov.headline.compared)}
            </span>
          </p>
          <p id="network-captured" class="text-sm text-base-content/70">
            {gettext("Campuses with numbers: %{n} of %{total}",
              n: @ov.headline.reported,
              total: @ov.headline.reported + @ov.headline.missing
            )}
          </p>
        </div>
      </section>

      <section
        :if={@trend && @trend.shown?}
        id="network-trend"
        class="overflow-hidden rounded-xl border border-base-300 bg-base-100"
      >
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">
          {gettext("Last 12 weeks")}
        </h2>
        <div class="px-4 py-3">
          <svg
            viewBox="0 0 600 120"
            class="w-full text-primary"
            role="img"
            aria-label={gettext("Network attendance over the last 12 weeks")}
          >
            <line x1="20" y1="100" x2="580" y2="100" class="stroke-base-300" stroke-width="1" />
            <polyline
              fill="none"
              stroke="currentColor"
              stroke-width="2"
              stroke-linejoin="round"
              stroke-linecap="round"
              points={Enum.map_join(@trend.points, " ", &"#{&1.x},#{&1.y}")}
            />
            <circle
              :for={p <- @trend.points}
              cx={p.x}
              cy={p.y}
              r="4"
              stroke="currentColor"
              stroke-width="2"
              class={if(p.partial?, do: "fill-base-100", else: "fill-current")}
            >
              <title>
                {gettext("Week of %{date}: %{total} people, %{n} of %{all} campuses",
                  date: p.monday,
                  total: p.total,
                  n: p.covered,
                  all: @trend.campuses
                )}
              </title>
            </circle>
          </svg>
          <p class="mt-1 text-xs text-base-content/60">
            {gettext(
              "Always the same %{n} campuses that reported last week. Hollow dots: some of them did not report that week.",
              n: @trend.campuses
            )}
          </p>
          <table class="sr-only" id="network-trend-table">
            <tr :for={p <- @trend.points}>
              <th>{p.monday}</th>
              <td>{p.total}</td>
              <td>{p.covered}/{@trend.campuses}</td>
            </tr>
          </table>
        </div>
      </section>

      <section
        :if={!@net.sin_datos and @ov.celebrate != []}
        id="celebrate"
        class="overflow-hidden rounded-xl border border-base-300 bg-base-100"
      >
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">
          {gettext("To celebrate")}
        </h2>
        <ul class="divide-y divide-base-300">
          <li :for={c <- @ov.celebrate} class="flex items-center gap-3 px-4 py-3 text-sm">
            <.icon name="hero-arrow-trending-up" class="size-5 text-success" />
            <span class="flex-1 truncate">{c.name}</span>
            <span class="text-base-content/60">
              {gettext("+%{n} people", n: c.change.diff)}
            </span>
          </li>
        </ul>
      </section>

      <section
        :if={!@net.sin_datos and @ov.accompany != []}
        id="accompany"
        class="overflow-hidden rounded-xl border border-base-300 bg-base-100"
      >
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">
          {gettext("To accompany")}
        </h2>
        <ul class="divide-y divide-base-300">
          <li :for={c <- @ov.accompany} class="flex items-center gap-3 px-4 py-3 text-sm">
            <.icon name="hero-heart" class="size-5 text-warning" />
            <span class="flex-1 truncate">{c.name}</span>
            <span :if={c[:avg_diff_pct]} class="text-base-content/60">
              {gettext("%{pct}% vs their average", pct: signed(c.avg_diff_pct))}
            </span>
          </li>
        </ul>
      </section>

      <section
        :if={!@net.sin_datos and (@ov.missing != [] or @ov.few_data > 0)}
        id="network-notes"
        class="space-y-1 rounded-xl border border-base-300 bg-base-100 px-4 py-3 text-sm text-base-content/70"
      >
        <p :if={@ov.missing != []} id="network-missing">
          {gettext("No attendance record this week")}: {names(@ov.missing)}
        </p>
        <p :if={@ov.few_data > 0} id="network-few-data">
          {gettext("%{n} campus(es) do not have enough weeks yet to judge a trend.",
            n: @ov.few_data
          )}
        </p>
      </section>

      <section :if={!@net.sin_datos} id="ask-assistant">
        <.link navigate={~p"/assistant"} class="btn btn-primary btn-soft w-full">
          <.icon name="hero-sparkles" class="size-5" />
          {gettext("Ask the assistant a question")}
        </.link>
      </section>

      <section
        :if={@counts.whatsapp}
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
        :if={@counts.whatsapp}
        id="recent"
        class="overflow-hidden rounded-xl border border-base-300 bg-base-100"
      >
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">
          {gettext("Recent reports")}
        </h2>
        <p :if={@recent == []} id="recent-empty" class="px-4 py-6 text-sm text-base-content/60">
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
              <p class="text-xs text-base-content/60">{name || r.chat_id} · {ago(r.received_at)}</p>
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
