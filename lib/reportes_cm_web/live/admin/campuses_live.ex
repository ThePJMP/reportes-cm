defmodule ReportesCmWeb.Admin.CampusesLive do
  @moduledoc """
  Campus sincronizados desde Church Metrics: horario, zona horaria, alias y
  qué líderes tienen cada uno por defecto. El alta se hace en Church Metrics.
  """
  use ReportesCmWeb, :live_view
  require Ash.Query

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

  alias ReportesCm.ChurchMetrics.Sync
  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Campus, Leader, Organization, ServiceTime}

  @days ~w(domingo lunes martes miércoles jueves viernes sábado)

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(q: "", filter: "active") |> load()}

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

  def handle_event("filter", params, socket),
    do: {:noreply, assign(socket, q: params["q"] || "", filter: params["filter"] || "active")}

  def handle_event("save_campus", %{"campus_id" => id} = params, socket) do
    row = Enum.find(socket.assigns.rows, &(&1.campus.id == id))

    attrs =
      Map.take(params, ~w(address city postal_code latitude longitude host_name host_phone notes))

    case row && Setup.edit_campus(row.campus, attrs, authorize?: false) do
      {:ok, campus} ->
        {:noreply, socket |> load() |> put_flash(:info, "Datos de #{campus.name} guardados")}

      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "No se guardó: revisa latitud (-90 a 90) y longitud (-180 a 180)"
         )}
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

    markers =
      for %{campus: c} <- rows, c.active, c.latitude && c.longitude do
        %{
          name: c.name,
          lat: c.latitude,
          lng: c.longitude,
          detail: [c.address, c.city] |> Enum.reject(&is_nil/1) |> Enum.join(", ")
        }
      end

    assign(socket,
      org: org,
      rows: rows,
      markers: markers,
      nav_counts: ReportesCm.AdminSummary.counts()
    )
  end

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :any, default: nil
  attr :class, :string, default: nil

  defp field(assigns) do
    ~H"""
    <label class={["flex flex-col gap-1 text-sm", @class]}>
      {@label}
      <input type="text" name={@name} value={@value} class="input input-sm" />
    </label>
    """
  end

  defp visible(rows, q, filter) do
    q = ReportesCm.Reports.Resolver.normalize(q)

    Enum.filter(rows, fn %{campus: c, leaders: leaders} ->
      matches? = q == "" or String.contains?(ReportesCm.Reports.Resolver.normalize(c.name), q)

      matches? and
        case filter do
          "active" -> c.active
          "inactive" -> not c.active
          "no_location" -> c.active and (is_nil(c.latitude) or is_nil(c.longitude))
          "no_leader" -> c.active and leaders == []
          _ -> true
        end
    end)
  end

  defp time_label(nil), do: "Sin horario"

  defp time_label(t),
    do: "#{Enum.at(@days, t.day_of_week)} #{String.slice(t.time_of_day || "", 0, 5)}"

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :shown, visible(assigns.rows, assigns.q, assigns.filter))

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

        <div :if={@markers != []} id="campus-map-wrap" class="space-y-1">
          <%!-- phx-update="ignore": Leaflet maneja su propio DOM --%>
          <div
            id="campus-map"
            phx-hook="CampusMap"
            phx-update="ignore"
            data-markers={Jason.encode!(@markers)}
            class="h-80 w-full overflow-hidden rounded-xl border border-base-300"
          >
          </div>
          <p class="text-xs text-base-content/60">
            {length(@markers)} de {length(@rows)} campus tienen ubicación.
          </p>
        </div>

        <p
          :if={@markers == [] and @rows != []}
          id="map-empty"
          class="rounded-lg bg-base-200 p-3 text-sm"
        >
          Captura latitud y longitud de un campus para verlo en el mapa.
        </p>

        <p :if={@rows == []} id="campuses-empty" class="rounded-lg bg-base-200 p-3 text-sm">
          Aún no hay campus. Crea uno en Church Metrics y pulsa «Sincronizar ahora».
        </p>

        <form
          :if={@rows != []}
          id="campus-filter"
          phx-change="filter"
          phx-submit="filter"
          class="flex flex-wrap items-center gap-2"
        >
          <input
            type="search"
            name="q"
            value={@q}
            placeholder="Buscar campus…"
            phx-debounce="300"
            aria-label="Buscar campus"
            class="input input-sm flex-1"
          />
          <select name="filter" aria-label="Filtrar" class="select select-sm">
            <option value="active" selected={@filter == "active"}>Activos</option>
            <option value="inactive" selected={@filter == "inactive"}>Inactivos</option>
            <option value="all" selected={@filter == "all"}>Todos</option>
            <option value="no_location" selected={@filter == "no_location"}>Sin ubicación</option>
            <option value="no_leader" selected={@filter == "no_leader"}>Sin líder</option>
          </select>
        </form>

        <p
          :if={@rows != [] and @shown == []}
          id="campuses-none"
          class="rounded-lg bg-base-200 p-3 text-sm"
        >
          Ningún campus coincide con el filtro.
        </p>

        <ul
          :if={@shown != []}
          id="campuses"
          class="divide-y divide-base-300 rounded-xl border border-base-300"
        >
          <li :for={r <- @shown} id={"campus-row-#{r.campus.id}"} class="space-y-1 p-3">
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
            <p :if={r.campus.address || r.campus.host_name} class="text-sm text-base-content/70">
              {[r.campus.address, r.campus.city, r.campus.postal_code && "CP #{r.campus.postal_code}"]
              |> Enum.reject(&is_nil/1)
              |> Enum.join(", ")}
              <span :if={r.campus.host_name}>· Anfitrión: {r.campus.host_name}</span>
            </p>
            <p class="text-sm text-base-content/70">
              <%= if r.leaders == [] do %>
                Sin líderes asignados
              <% else %>
                Líderes: {Enum.map_join(r.leaders, ", ", &(&1.name || List.first(&1.chat_ids)))}
              <% end %>
            </p>
            <details class="pt-1">
              <summary class="cursor-pointer text-sm text-primary">Editar datos del campus</summary>
              <form
                id={"campus-form-#{r.campus.id}"}
                phx-submit="save_campus"
                class="mt-2 grid gap-2 sm:grid-cols-2"
              >
                <input type="hidden" name="campus_id" value={r.campus.id} />
                <.field
                  name="address"
                  label="Dirección"
                  value={r.campus.address}
                  class="sm:col-span-2"
                />
                <.field name="city" label="Ciudad" value={r.campus.city} />
                <.field name="postal_code" label="Código postal" value={r.campus.postal_code} />
                <.field name="latitude" label="Latitud" value={r.campus.latitude} />
                <.field name="longitude" label="Longitud" value={r.campus.longitude} />
                <.field name="host_name" label="Anfitrión" value={r.campus.host_name} />
                <.field
                  name="host_phone"
                  label="Teléfono del anfitrión"
                  value={r.campus.host_phone}
                />
                <.field name="notes" label="Notas" value={r.campus.notes} class="sm:col-span-2" />
                <button class="btn btn-sm btn-primary sm:col-span-2">Guardar</button>
              </form>
            </details>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end
end
