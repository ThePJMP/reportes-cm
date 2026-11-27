defmodule ReportesCmWeb.Admin.CampusLive do
  @moduledoc """
  One campus: where it stands against its own recent average, 12 weeks of attendance (a week
  without a record is left blank, never drawn as zero) and the leaders' own words.
  """
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_workspace}

  alias ReportesCm.Assistant.Queries

  @weeks 12
  @chart %{w: 640, h: 260, left: 44, right: 12, top: 12, bottom: 28}

  @impl true
  def mount(%{"name" => name}, _session, socket) do
    user = socket.assigns.current_user

    with {:ok, health} <- Queries.campus_health(user, name),
         {:ok, series} <- Queries.weekly_series(user, name, @weeks, nil),
         {:ok, notes} <- Queries.recent_reports(user, name, 3) do
      weeks = Enum.reverse(series.weeks)

      {:ok,
       assign(socket,
         counts: socket.assigns.nav_counts,
         name: health.campus,
         health: health,
         weeks: weeks,
         missing: Enum.count(weeks, &(not &1.recorded)),
         chart: chart(weeks),
         notes: notes.reports
       )}
    else
      _ ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Campus not found."))
         |> push_navigate(to: ~p"/admin/campuses")}
    end
  end

  defp chart(weeks) do
    c = @chart
    vals = for %{value: v} <- weeks, v != nil, do: v
    {lo, hi} = if vals == [], do: {0, 1}, else: Enum.min_max(vals)
    lo = max(lo - max(round((hi - lo) * 0.2), 1), 0)
    hi = hi + max(round((hi - lo) * 0.1), 1)
    step = (c.w - c.left - c.right) / max(length(weeks) - 1, 1)
    y = fn v -> c.top + (c.h - c.top - c.bottom) * (1 - (v - lo) / (hi - lo)) end

    points =
      for {w, i} <- Enum.with_index(weeks),
          do: %{x: Float.round(c.left + i * step, 1), v: w.value, monday: w.monday}

    points = for p <- points, do: Map.put(p, :y, p.v && Float.round(y.(p.v) * 1.0, 1))

    segments =
      points
      |> Enum.chunk_by(&(&1.v == nil))
      |> Enum.reject(&(hd(&1).v == nil))
      |> Enum.map(fn run -> Enum.map_join(run, " ", &"#{&1.x},#{&1.y}") end)

    ticks =
      for f <- [0, 0.5, 1],
          v = round(lo + (hi - lo) * f),
          do: %{label: v, y: Float.round(y.(v) * 1.0, 1)}

    %{
      points: points,
      segments: segments,
      ticks: ticks,
      left: c.left,
      right: c.w - c.right,
      base: c.h - c.bottom
    }
  end

  defp badge(%{health: h}) when h in [:deteriorating],
    do: {gettext("Declining attendance"), "bg-warning/15 text-warning"}

  defp badge(%{health: :watch}), do: {gettext("Worth monitoring"), "bg-warning/15 text-warning"}

  defp badge(%{health: h}) when h in [:strong, :improving],
    do: {gettext("Positive trend"), "bg-success/15 text-success"}

  defp badge(%{health: :no_data}),
    do: {gettext("No attendance record"), "bg-base-200 text-base-content/70"}

  defp badge(_), do: nil

  defp num(nil), do: "—"
  defp num(n) when is_float(n), do: n |> round() |> Integer.to_string()
  defp num(n), do: Integer.to_string(n)

  defp short(date), do: Calendar.strftime(date, "%b %-d")

  defp note_date(%{service_date: %Date{} = d}), do: short(d)
  defp note_date(%{received_at: at}), do: short(DateTime.to_date(at))

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :badge, badge(assigns.health))

    ~H"""
    <Layouts.app flash={@flash} active={:campuses} counts={@counts} wide>
      <nav id="campus-crumb" class="text-sm text-base-content/70">
        <.link navigate={~p"/admin/campuses"} class="hover:text-primary">Campus</.link> / {@name}
      </nav>

      <header class="flex flex-wrap items-center justify-between gap-3">
        <h1 class="flex flex-wrap items-center gap-3 font-serif text-3xl font-medium tracking-tight">
          {@name}
          <span
            :if={@badge}
            id="campus-badge"
            class={["rounded-full px-2.5 py-0.5 font-sans text-xs font-medium", elem(@badge, 1)]}
          >
            {elem(@badge, 0)}
          </span>
        </h1>
        <.link
          id="ask-about-campus"
          navigate={
            ~p"/assistant?#{[q: gettext("How has %{name} changed over 12 weeks?", name: @name)]}"
          }
          class="rounded-full bg-primary px-4 py-1.5 text-sm font-medium text-white transition hover:brightness-110"
        >
          {gettext("Ask AIde about %{name}", name: @name)}
        </.link>
      </header>

      <dl id="campus-stats" class="grid gap-3 sm:grid-cols-3">
        <div class="rounded-xl border border-base-300 bg-base-100 px-4 py-3">
          <dt class="text-sm text-base-content/70">{gettext("Latest week")}</dt>
          <dd id="campus-current" class="font-serif text-3xl font-medium tabular-nums">
            {num(@health[:current])}
          </dd>
        </div>
        <div class="rounded-xl border border-base-300 bg-base-100 px-4 py-3">
          <dt class="text-sm text-base-content/70">{gettext("Recent average")}</dt>
          <dd id="campus-average" class="font-serif text-3xl font-medium tabular-nums">
            {num(@health[:reference_avg])}
          </dd>
          <p :if={@health[:reference_weeks]} class="text-xs text-base-content/70">
            {gettext("Previous %{n} recorded weeks", n: @health.reference_weeks)}
          </p>
        </div>
        <div class="rounded-xl border border-base-300 bg-base-100 px-4 py-3">
          <dt class="text-sm text-base-content/70">{gettext("Weeks without a record")}</dt>
          <dd id="campus-missing" class="font-serif text-3xl font-medium tabular-nums">
            {@missing}
          </dd>
          <p class="text-xs text-base-content/70">{gettext("in the last %{n}", n: length(@weeks))}</p>
        </div>
      </dl>

      <div class="grid gap-4 lg:grid-cols-[1.25fr_1fr] lg:items-start">
        <section id="campus-history" class="rounded-xl border border-base-300 bg-base-100 p-4">
          <h2 class="text-sm font-semibold">{gettext("Weekly history")}</h2>
          <p class="mb-2 text-xs text-base-content/70">
            {gettext("A week without a record is left blank.")}
          </p>
          <svg
            viewBox="0 0 640 260"
            class="w-full text-primary"
            role="img"
            aria-label={gettext("Weekly attendance of %{name}", name: @name)}
          >
            <g :for={t <- @chart.ticks}>
              <line x1={@chart.left} x2={@chart.right} y1={t.y} y2={t.y} class="stroke-base-300" />
              <text
                x={@chart.left - 8}
                y={t.y + 4}
                text-anchor="end"
                class="fill-base-content/60 text-[11px]"
              >
                {t.label}
              </text>
            </g>
            <polyline
              :for={seg <- @chart.segments}
              points={seg}
              fill="none"
              stroke="currentColor"
              stroke-width="2"
              stroke-linejoin="round"
            />
            <%= for {p, i} <- Enum.with_index(@chart.points) do %>
              <circle :if={p.v} cx={p.x} cy={p.y} r="3.5" fill="currentColor">
                <title>{short(p.monday)}: {p.v}</title>
              </circle>
              <line
                :if={!p.v}
                x1={p.x}
                x2={p.x}
                y1={@chart.base - 6}
                y2={@chart.base}
                class="stroke-warning"
                stroke-width="2"
                stroke-dasharray="2 2"
              />
              <text
                :if={rem(i, 2) == 0}
                x={p.x}
                y={@chart.base + 18}
                text-anchor="middle"
                class="fill-base-content/60 text-[11px]"
              >
                {short(p.monday)}
              </text>
            <% end %>
          </svg>
          <table class="sr-only" id="campus-history-table">
            <tr :for={w <- @weeks}>
              <th>{w.monday}</th>
              <td>{if w.recorded, do: w.value, else: gettext("no record")}</td>
            </tr>
          </table>
        </section>

        <section id="campus-notes" class="rounded-xl border border-base-300 bg-base-100 p-4">
          <h2 class="text-sm font-semibold">{gettext("Leader notes")}</h2>
          <p :if={@notes == []} id="campus-notes-empty" class="mt-2 text-sm text-base-content/70">
            {gettext("No notes from leaders recently.")}
          </p>
          <blockquote
            :for={n <- @notes}
            class="mt-3 border-l-[3px] border-warning pl-3 font-serif text-base leading-snug"
          >
            {String.slice(n.text, 0, 280)}
            <footer class="mt-1 font-sans text-xs text-base-content/70">
              {n.leader_name} · {note_date(n)}
            </footer>
          </blockquote>
          <p :if={@notes != []} class="mt-3 text-xs text-base-content/70">
            {gettext("Notes are leaders' own words. They aren't measured data.")}
          </p>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
