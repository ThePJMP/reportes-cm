defmodule ReportesCmWeb.Admin.DashboardLive do
  @moduledoc """
  Admin overview. Always: last week's network status from the Church Metrics mirror.
  With WhatsApp on, also what needs action and the recent bot reports.
  """
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

  alias ReportesCm.AdminSummary
  alias ReportesCm.Assistant.Queries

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
       missing: missing
     )}
  end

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
      <section id="network" class="overflow-hidden rounded-xl border border-base-300 bg-base-100">
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">
          {gettext("Network, last complete week")}
        </h2>
        <p :if={@net.sin_datos} id="network-empty" class="px-4 py-6 text-sm text-base-content/60">
          {gettext("No data for this week yet. It syncs from Church Metrics every day.")}
        </p>
        <div :if={!@net.sin_datos} class="space-y-2 px-4 py-4 text-sm">
          <p id="network-captured">
            {gettext("Campuses with numbers: %{n} of %{total}",
              n: length(@net.captured),
              total: length(@net.captured) + length(@missing)
            )}
          </p>
          <p :if={@net.totals[:asistencia]} id="network-total">
            {gettext("Total attendance")}: <strong>{@net.totals[:asistencia]}</strong>
            <span :if={@net.previous_total} class="text-base-content/60">
              ({gettext("previous week")}: {@net.previous_total})
            </span>
          </p>
          <p :if={@missing != []} id="network-missing" class="text-base-content/70">
            {gettext("Missing")}: {Enum.join(@missing, ", ")}
          </p>
        </div>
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
