defmodule ReportesCmWeb.Admin.CampusesLive do
  @moduledoc """
  Campus sincronizados desde Church Metrics: horario, zona horaria, alias y
  qué líderes tienen cada uno por defecto. El alta se hace en Church Metrics.
  """
  use ReportesCmWeb, :live_view
  require Ash.Query

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

  alias ReportesCm.ChurchMetrics.Sync
  alias ReportesCm.Setup.{Campus, Leader, Organization, ServiceTime}

  @days ~w(domingo lunes martes miércoles jueves viernes sábado)

  @impl true
  def mount(_params, _session, socket), do: {:ok, load(socket)}

  @impl true
  def handle_event("sync", _, %{assigns: %{org: nil}} = socket), do: {:noreply, socket}

  def handle_event("sync", _, socket) do
    case Sync.run(socket.assigns.org) do
      {:ok, %{campuses: n}} ->
        {:noreply, socket |> load() |> put_flash(:info, "Sincronizado: #{n} campus")}

      {:error, _} ->
        # Sin detalle de la respuesta: podría traer datos de la cuenta.
        {:noreply, put_flash(socket, :error, "No se pudo sincronizar con Church Metrics")}
    end
  end

  defp load(socket) do
    org = Ash.read!(Organization, authorize?: false) |> List.first()

    {campuses, times, leaders} =
      if org do
        read = fn r ->
          r |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)
        end

        {read.(Campus) |> Enum.sort_by(&{!&1.active, &1.name}), read.(ServiceTime), read.(Leader)}
      else
        {[], [], []}
      end

    times = Map.new(times, &{&1.cm_id, &1})

    rows =
      for c <- campuses do
        %{
          campus: c,
          time: times[c.service_time_cm_id],
          leaders: Enum.filter(leaders, &(&1.campus_id == c.id and &1.status == :authorized))
        }
      end

    assign(socket, org: org, rows: rows, nav_counts: ReportesCm.AdminSummary.counts())
  end

  defp time_label(nil), do: "Sin horario"

  defp time_label(t),
    do: "#{Enum.at(@days, t.day_of_week)} #{String.slice(t.time_of_day || "", 0, 5)}"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      active={:campuses}
      counts={@nav_counts}
      title="Campus"
      subtitle="Se crean en Church Metrics y aquí se sincronizan."
    >
      <div class="space-y-4">
        <div class="flex justify-end">
          <button id="sync-campuses" phx-click="sync" class="btn btn-sm btn-soft">
            <.icon name="hero-arrow-path" class="size-4" /> Sincronizar ahora
          </button>
        </div>

        <p :if={@rows == []} id="campuses-empty" class="rounded-lg bg-base-200 p-3 text-sm">
          Aún no hay campus. Crea uno en Church Metrics y pulsa «Sincronizar ahora».
        </p>

        <ul
          :if={@rows != []}
          id="campuses"
          class="divide-y divide-base-300 rounded-xl border border-base-300"
        >
          <li :for={r <- @rows} id={"campus-row-#{r.campus.id}"} class="space-y-1 p-3">
            <div class="flex items-center gap-2">
              <span class="font-medium">{r.campus.name}</span>
              <span :if={!r.campus.active} class="badge badge-ghost">Inactivo</span>
            </div>
            <p class="text-sm text-base-content/70">
              {time_label(r.time)} · {r.campus.cm_timezone || "sin zona horaria"}
            </p>
            <p :if={r.campus.aliases != []} class="text-sm text-base-content/70">
              Alias: {Enum.join(r.campus.aliases, ", ")}
            </p>
            <p class="text-sm text-base-content/70">
              <%= if r.leaders == [] do %>
                Sin líderes asignados
              <% else %>
                Líderes: {Enum.map_join(r.leaders, ", ", &(&1.name || List.first(&1.chat_ids)))}
              <% end %>
            </p>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end
end
