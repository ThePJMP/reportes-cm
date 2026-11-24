defmodule ReportesCmWeb.Admin.DashboardLive do
  @moduledoc "Resumen del admin: lo que espera una acción y los reportes recientes."
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

  alias ReportesCm.AdminSummary

  @impl true
  def mount(_params, _session, socket) do
    %{week: week, recent: recent} = AdminSummary.activity()
    {:ok, assign(socket, week: week, recent: recent, counts: socket.assigns.nav_counts)}
  end

  @statuses %{
    received: {"Recibido", "badge-ghost"},
    held: {"Sin autorizar", "badge-ghost"},
    needs_confirmation: {"Esperando confirmación", "badge-warning"},
    parsed: {"Procesado", "badge-info"},
    posted: {"Registrado", "badge-success"},
    needs_review: {"Por revisar", "badge-warning"},
    ignored: {"Ignorado", "badge-ghost"},
    failed: {"Falló", "badge-error"}
  }

  defp status({s, _}), do: Map.fetch!(@statuses, s.status)

  defp snippet(text),
    do: text |> String.split("\n", trim: true) |> List.first() |> String.slice(0, 80)

  defp ago(at) do
    mins = DateTime.diff(DateTime.utc_now(), at, :minute)

    cond do
      mins < 1 -> "ahora"
      mins < 60 -> "hace #{mins} min"
      mins < 60 * 24 -> "hace #{div(mins, 60)} h"
      true -> "hace #{div(mins, 60 * 24)} d"
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      active={:dashboard}
      counts={@counts}
      title="Resumen"
      subtitle={"#{@week} reporte(s) en los últimos 7 días"}
    >
      <section id="attention" class="overflow-hidden rounded-xl border border-base-300 bg-base-100">
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">Necesita atención</h2>
        <ul class="divide-y divide-base-300">
          <li :if={@counts.leaders > 0}>
            <.link
              id="attention-leaders"
              navigate={~p"/admin/leaders"}
              class="flex items-center gap-3 px-4 py-3 text-sm transition hover:bg-base-200"
            >
              <.icon name="hero-user-plus" class="size-5 text-warning" />
              <span class="flex-1">
                {@counts.leaders} líder(es) esperan autorización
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
                {@counts.review} reporte(s) por revisar<span :if={@counts.failed > 0}> ({@counts.failed} con error)</span>
              </span>
              <.icon name="hero-chevron-right" class="size-4 text-base-content/40" />
            </.link>
          </li>
          <li
            :if={@counts.leaders == 0 and @counts.review == 0}
            id="attention-empty"
            class="flex items-center gap-3 px-4 py-4 text-sm text-base-content/70"
          >
            <.icon name="hero-check-circle" class="size-5 text-success" /> Todo al día.
          </li>
        </ul>
      </section>

      <section id="recent" class="overflow-hidden rounded-xl border border-base-300 bg-base-100">
        <h2 class="border-b border-base-300 px-4 py-3 text-sm font-semibold">Reportes recientes</h2>
        <p :if={@recent == []} id="recent-empty" class="px-4 py-6 text-sm text-base-content/60">
          Aún no llega ningún reporte. Cuando un líder autorizado le escriba al bot, aparecerá aquí.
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
            <span class={["badge badge-sm", elem(status(row), 1)]}>{elem(status(row), 0)}</span>
          </li>
        </ul>
      </section>
    </Layouts.app>
    """
  end

  # Notas del líder (de la plantilla o de Claude), si las hay.
  defp notes(%{extraction: %{"groups" => groups}}),
    do: for(%{"notes" => n} when is_binary(n) <- groups, do: n)

  defp notes(_), do: []
end
