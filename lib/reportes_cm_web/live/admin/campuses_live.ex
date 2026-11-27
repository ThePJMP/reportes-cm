defmodule ReportesCmWeb.Admin.CampusesLive do
  @moduledoc """
  Campuses synced from Church Metrics: schedule, time zone, aliases and
  which leaders each one has by default. New campuses are created here and pushed to
  Church Metrics; whatever changes there arrives on sync.
  """
  use ReportesCmWeb, :live_view
  require Ash.Query

  on_mount {ReportesCmWeb.LiveUserAuth, :live_workspace}

  alias ReportesCm.ChurchMetrics.{Campuses, Sync}
  alias ReportesCm.Metrics
  alias ReportesCm.Reports.CmRecord
  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Campus, Category, Leader, Organization, ServiceTime}

  @days [
    gettext_noop("Sunday"),
    gettext_noop("Monday"),
    gettext_noop("Tuesday"),
    gettext_noop("Wednesday"),
    gettext_noop("Thursday"),
    gettext_noop("Friday"),
    gettext_noop("Saturday")
  ]
  # Health state (CM operational report) → {color, label}.
  @health %{
    deteriorating: {"#c0392b", gettext_noop("Deteriorating")},
    watch: {"#e67e22", gettext_noop("Under watch")},
    incomplete: {"#e67e22", gettext_noop("Incomplete data")},
    recovering: {"#2980b9", gettext_noop("Recovering")},
    strong: {"#27ae60", gettext_noop("Strong")},
    improving: {"#27ae60", gettext_noop("Improving")},
    stable: {"#64748b", gettext_noop("Stable")},
    no_history: {"#94a3b8", gettext_noop("Not enough history")}
  }
  @no_report {"#cbd5e1", gettext_noop("No attendance record")}

  @impl true
  def mount(_params, _session, socket),
    do:
      {:ok,
       socket
       |> assign(q: "", filter: "active", week: nil, metric: :asistencia, metric_options: [])
       |> load()}

  @impl true
  def handle_event("sync", _, %{assigns: %{org: nil}} = socket), do: {:noreply, socket}

  def handle_event("sync", _, socket) do
    case Sync.run(socket.assigns.org) do
      {:ok, %{campuses: n}} ->
        {:noreply, socket |> load() |> put_flash(:info, gettext("Synced: %{n} campuses", n: n))}

      {:error, _} ->
        # No response details: they could carry account data.
        {:noreply, put_flash(socket, :error, gettext("Could not sync with Church Metrics"))}
    end
  end

  def handle_event("create_campus", %{"campus" => p}, %{assigns: %{org: org}} = socket)
      when not is_nil(org) do
    attrs = %{
      name: p["name"],
      day_of_week: parse_day(p["day_of_week"]),
      time_of_day: p["time_of_day"],
      timezone: default_timezone(socket.assigns.rows)
    }

    case Campuses.create(org, attrs) do
      {:ok, campus} ->
        {:noreply,
         socket
         |> load()
         |> put_flash(:info, gettext("%{campus} created in Church Metrics", campus: campus.name))}

      {:error, :invalid} ->
        {:noreply, put_flash(socket, :error, gettext("Enter a name and a valid time"))}

      {:error, {:service_time, campus, _}} ->
        {:noreply,
         socket
         |> load()
         |> put_flash(
           :error,
           gettext(
             "%{campus} was created, but its schedule could not be created: add it in Church Metrics",
             campus: campus.name
           )
         )}

      {:error, _} ->
        # No response details: they could carry account data.
        {:noreply, put_flash(socket, :error, gettext("Church Metrics did not accept the campus"))}
    end
  end

  def handle_event("deactivate_campus", %{"id" => id}, socket) do
    row = Enum.find(socket.assigns.rows, &(&1.campus.id == id))

    case row && Campuses.deactivate(socket.assigns.org, row.campus) do
      {:ok, campus} ->
        {:noreply,
         socket
         |> load()
         |> put_flash(:info, gettext("%{campus} deactivated", campus: campus.name))}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Could not deactivate in Church Metrics"))}
    end
  end

  def handle_event("filter", params, socket),
    do: {:noreply, assign(socket, q: params["q"] || "", filter: params["filter"] || "active")}

  def handle_event("no_report", _, socket),
    do: {:noreply, assign(socket, q: "", filter: "no_report")}

  def handle_event("map", params, socket) do
    metric =
      Enum.find_value(socket.assigns.metric_options, :asistencia, fn {_, m} ->
        to_string(m) == params["metric"] && m
      end)

    week =
      Enum.find(socket.assigns.mondays, &(Date.to_iso8601(&1) == params["week"])) ||
        socket.assigns.week

    {:noreply, socket |> assign(week: week, metric: metric) |> load() |> push_markers()}
  end

  def handle_event("save_campus", %{"campus_id" => id} = params, socket) do
    row = Enum.find(socket.assigns.rows, &(&1.campus.id == id))

    attrs =
      Map.take(params, ~w(address city postal_code latitude longitude host_name host_phone notes))

    case row && Setup.edit_campus(row.campus, attrs, authorize?: false) do
      {:ok, campus} ->
        {:noreply,
         socket
         |> load()
         |> push_markers()
         |> put_flash(:info, gettext("%{campus} details saved", campus: campus.name))}

      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Not saved: check latitude (-90 to 90) and longitude (-180 to 180)")
         )}
    end
  end

  defp parse_day(day) do
    case Integer.parse(day || "") do
      {n, ""} -> n
      _ -> nil
    end
  end

  # New campuses use the CM time zone the others already use.
  defp default_timezone(rows),
    do: Enum.find_value(rows, "Central Time (US & Canada)", & &1.campus.cm_timezone)

  defp load(socket) do
    org = Ash.read!(Organization, authorize?: false) |> List.first()

    {campuses, times, leaders} =
      if org do
        read = fn r ->
          r |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)
        end

        # WhatsApp leaders only exist while WhatsApp is on.
        leaders =
          if Organization.whatsapp?(org),
            do:
              Leader
              |> Ash.Query.filter(organization_id == ^org.id)
              |> Ash.read!(authorize?: false),
            else: []

        {read.(Campus) |> Enum.sort_by(&{!&1.active, &1.name}), read.(ServiceTime), leaders}
      else
        {[], [], []}
      end

    times = Map.new(times, &{&1.cm_id, &1})

    users =
      socket.assigns.current_user
      |> ReportesCm.Accounts.list_users()
      |> Enum.filter(&(&1.active and &1.role != :admin))

    rows =
      for c <- campuses do
        %{
          campus: c,
          time: times[c.service_time_cm_id],
          leaders: Enum.filter(leaders, &(c.id in &1.campus_ids and &1.status == :authorized)),
          users: Enum.filter(users, &(c.id in &1.campus_ids))
        }
      end

    {weeks, mondays, week, categories} = history(org, socket.assigns[:week])
    metric = socket.assigns.metric

    rows =
      for r <- rows,
          do: Map.put(r, :reported?, Enum.any?(weeks[r.campus.cm_id] || [], &(&1.monday == week)))

    markers =
      for %{campus: c} <- rows, c.active, c.latitude && c.longitude do
        marker(c, weeks[c.cm_id] || [], week, metric)
      end

    counted = Enum.filter(categories, &Metrics.bucket/1)

    assign(socket,
      metric_options: [{"Total", :asistencia} | Enum.map(counted, &{&1.name, &1.cm_id})],
      org: org,
      rows: rows,
      markers: markers,
      mondays: mondays,
      week: week,
      unreported: Enum.count(rows, &(&1.campus.active and not &1.reported?)),
      active_count: Enum.count(rows, & &1.campus.active),
      nav_counts: ReportesCm.AdminSummary.counts()
    )
  end

  defp history(nil, _), do: {%{}, [], nil, []}

  defp history(org, selected) do
    read = fn r ->
      r |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)
    end

    categories = read.(Category)
    since = DateTime.add(DateTime.utc_now(), -16 * 7 * 86_400)

    records =
      CmRecord
      |> Ash.Query.filter(organization_id == ^org.id and service_at >= ^since)
      |> Ash.read!(authorize?: false)

    # The map shows attendance weeks: independent/money-only weeks do not make a campus "reported".
    weeks =
      records
      |> Metrics.weekly(categories, org.timezone)
      |> Map.new(fn {id, ws} -> {id, Enum.filter(ws, & &1.captured)} end)

    mondays =
      weeks
      |> Map.values()
      |> List.flatten()
      |> Enum.map(& &1.monday)
      |> Enum.uniq()
      |> Enum.sort({:desc, Date})
      |> Enum.take(12)

    this_week = Metrics.monday(DateTime.utc_now(), org.timezone)

    # By default, the last complete week (the current one is almost always partial).
    default = Enum.find(mondays, List.first(mondays), &(Date.compare(&1, this_week) == :lt))
    {weeks, mondays, if(selected in mondays, do: selected, else: default), categories}
  end

  defp marker(c, weeks, week, metric) do
    current = Enum.find(weeks, &(&1.monday == week))

    {color, state} =
      if current do
        upto = Enum.filter(weeks, &(Date.compare(&1.monday, week) != :gt))
        Map.get(@health, Metrics.campus(upto).health, @no_report) |> translate_state()
      else
        translate_state(@no_report)
      end

    value = current && Metrics.value(current, metric)

    %{
      name: c.name,
      lat: c.latitude,
      lng: c.longitude,
      detail: [c.address, c.city] |> Enum.reject(&is_nil/1) |> Enum.join(", "),
      value: value,
      color: color,
      state: state,
      radius: if(value, do: min(8 + 4 * :math.sqrt(value), 40), else: 7)
    }
  end

  defp push_markers(socket),
    do: push_event(socket, "markers", %{markers: socket.assigns.markers})

  defp translate_state({color, label}), do: {color, Gettext.gettext(ReportesCmWeb.Gettext, label)}

  defp week_label(%Date{} = monday), do: "#{monday.day}/#{monday.month}/#{monday.year}"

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

    Enum.filter(rows, fn %{campus: c, leaders: leaders, users: users} = row ->
      matches? = q == "" or String.contains?(ReportesCm.Reports.Resolver.normalize(c.name), q)

      matches? and
        case filter do
          "active" -> c.active
          "inactive" -> not c.active
          "no_location" -> c.active and (is_nil(c.latitude) or is_nil(c.longitude))
          "no_leader" -> c.active and leaders == [] and users == []
          "no_report" -> c.active and not row.reported?
          _ -> true
        end
    end)
  end

  defp days, do: Enum.map(@days, &Gettext.gettext(ReportesCmWeb.Gettext, &1))

  defp legend,
    do:
      (Map.values(@health) ++ [@no_report])
      |> Enum.map(&translate_state/1)
      |> Enum.uniq()
      |> Enum.sort_by(&elem(&1, 1))

  defp time_label(nil), do: gettext("No schedule")

  defp time_label(t),
    do: "#{Enum.at(days(), t.day_of_week)} #{String.slice(t.time_of_day || "", 0, 5)}"

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :shown, visible(assigns.rows, assigns.q, assigns.filter))

    ~H"""
    <Layouts.app
      flash={@flash}
      active={:campuses}
      counts={@nav_counts}
      title="Campus"
      subtitle={
        gettext("Created here and pushed to Church Metrics; whatever changes there arrives on sync.")
      }
    >
      <div class="space-y-4">
        <div class="flex justify-end">
          <button id="sync-campuses" phx-click="sync" class="btn btn-sm btn-soft">
            <.icon name="hero-arrow-path" class="size-4" /> {gettext("Sync now")}
          </button>
        </div>

        <details :if={@org} id="new-campus" class="rounded-xl border border-base-300 p-3">
          <summary class="cursor-pointer text-sm font-medium text-primary">
            {gettext("New campus")}
          </summary>
          <form
            id="new-campus-form"
            phx-submit="create_campus"
            class="mt-3 grid gap-2 sm:grid-cols-[2fr_1fr_1fr_auto] sm:items-end"
          >
            <label class="flex flex-col gap-1 text-sm">
              {gettext("Name")}
              <input
                type="text"
                name="campus[name]"
                required
                maxlength="80"
                placeholder="GP 101 SM 22"
                class="input input-sm"
              />
            </label>
            <label class="flex flex-col gap-1 text-sm">
              {gettext("Meeting day")}
              <select name="campus[day_of_week]" class="select select-sm">
                <option :for={{d, i} <- Enum.with_index(days())} value={i} selected={i == 4}>
                  {d}
                </option>
              </select>
            </label>
            <label class="flex flex-col gap-1 text-sm">
              {gettext("Time")}
              <input
                type="time"
                name="campus[time_of_day]"
                value="20:00"
                required
                class="input input-sm"
              />
            </label>
            <button class="btn btn-sm btn-primary">{gettext("Create in Church Metrics")}</button>
          </form>
        </details>

        <div :if={@markers != []} id="campus-map-wrap" class="space-y-2">
          <form id="map-controls" phx-change="map" class="flex flex-wrap items-center gap-2">
            <select name="week" aria-label={gettext("Week")} class="select select-sm">
              <option
                :for={m <- @mondays}
                value={Date.to_iso8601(m)}
                selected={m == @week}
              >
                {gettext("Week of %{date}", date: week_label(m))}
              </option>
            </select>
            <select name="metric" aria-label={gettext("Metric")} class="select select-sm">
              <option :for={{label, key} <- @metric_options} value={key} selected={key == @metric}>
                {label}
              </option>
            </select>
            <button
              :if={@unreported > 0}
              id="unreported"
              type="button"
              phx-click="no_report"
              class="btn btn-sm btn-soft"
            >
              {gettext("%{n} of %{total} without a report", n: @unreported, total: @active_count)}
            </button>
          </form>
          <%!-- phx-update="ignore": Leaflet manages its own DOM; changes arrive via push_event --%>
          <div
            id="campus-map"
            phx-hook="CampusMap"
            phx-update="ignore"
            data-markers={Jason.encode!(@markers)}
            class="h-80 w-full overflow-hidden rounded-xl border border-base-300"
          >
          </div>
          <ul id="map-legend" class="flex flex-wrap gap-x-4 gap-y-1 text-xs text-base-content/70">
            <li :for={{color, label} <- legend()} class="flex items-center gap-1">
              <span class="inline-block size-3 rounded-full" style={"background:#{color}"}></span>
              {label}
            </li>
          </ul>
          <p class="text-xs text-base-content/60">
            {gettext("%{n} of %{total} campuses have a location. Size is the week's value.",
              n: length(@markers),
              total: length(@rows)
            )}
          </p>
        </div>

        <p
          :if={@markers == [] and @rows != []}
          id="map-empty"
          class="rounded-lg bg-base-200 p-3 text-sm"
        >
          {gettext("Enter a campus's latitude and longitude to see it on the map.")}
        </p>

        <p :if={@rows == []} id="campuses-empty" class="rounded-lg bg-base-200 p-3 text-sm">
          {gettext(
            "No campuses yet. Create one here or press «Sync now» to bring in Church Metrics'."
          )}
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
            placeholder={gettext("Search campuses…")}
            phx-debounce="300"
            aria-label={gettext("Search campuses")}
            class="input input-sm flex-1"
          />
          <select name="filter" aria-label={gettext("Filter")} class="select select-sm">
            <option value="active" selected={@filter == "active"}>{gettext("Active")}</option>
            <option value="inactive" selected={@filter == "inactive"}>{gettext("Inactive")}</option>
            <option value="all" selected={@filter == "all"}>{gettext("All")}</option>
            <option value="no_location" selected={@filter == "no_location"}>
              {gettext("No location")}
            </option>
            <option value="no_leader" selected={@filter == "no_leader"}>
              {gettext("No leader")}
            </option>
            <option value="no_report" selected={@filter == "no_report"}>
              {gettext("No attendance record")}
            </option>
          </select>
        </form>

        <p
          :if={@rows != [] and @shown == []}
          id="campuses-none"
          class="rounded-lg bg-base-200 p-3 text-sm"
        >
          {gettext("No campus matches the filter.")}
        </p>

        <ul
          :if={@shown != []}
          id="campuses"
          class="divide-y divide-base-300 rounded-xl border border-base-300"
        >
          <li :for={r <- @shown} id={"campus-row-#{r.campus.id}"} class="space-y-1 p-3">
            <div class="flex items-center gap-2">
              <.link
                navigate={~p"/admin/campuses/#{r.campus.name}"}
                class="font-medium hover:text-primary"
              >{r.campus.name}</.link>
              <span :if={!r.campus.active} class="badge badge-ghost">{gettext("Inactive")}</span>
              <button
                :if={r.campus.active}
                id={"deactivate-#{r.campus.id}"}
                phx-click="deactivate_campus"
                phx-value-id={r.campus.id}
                data-confirm={
                  gettext("Deactivate %{campus} in Church Metrics too?", campus: r.campus.name)
                }
                class="btn btn-xs btn-ghost ml-auto"
              >
                {gettext("Deactivate")}
              </button>
            </div>
            <p class="text-sm text-base-content/70">
              {time_label(r.time)} · {r.campus.cm_timezone || gettext("no time zone")}
            </p>
            <p :if={r.campus.aliases != []} class="text-sm text-base-content/70">
              {gettext("Aliases")}: {Enum.join(r.campus.aliases, ", ")}
            </p>
            <p :if={r.campus.address || r.campus.host_name} class="text-sm text-base-content/70">
              {[
                r.campus.address,
                r.campus.city,
                r.campus.postal_code && "#{gettext("ZIP")} #{r.campus.postal_code}"
              ]
              |> Enum.reject(&is_nil/1)
              |> Enum.join(", ")}
              <span :if={r.campus.host_name}>· {gettext("Host")}: {r.campus.host_name}</span>
            </p>
            <p class="text-sm text-base-content/70">
              <%= if r.leaders == [] and r.users == [] do %>
                {gettext("No leaders assigned")}
              <% end %>
              <span :if={r.users != []} id={"campus-users-#{r.campus.id}"}>
                {gettext("Users")}: {Enum.map_join(r.users, ", ", &to_string(&1.email))}
              </span>
              <span :if={r.leaders != []}>
                {gettext("Leaders")}: {Enum.map_join(
                  r.leaders,
                  ", ",
                  &(&1.name || List.first(&1.chat_ids))
                )}
              </span>
            </p>
            <details class="pt-1">
              <summary class="cursor-pointer text-sm text-primary">
                {gettext("Edit campus details")}
              </summary>
              <form
                id={"campus-form-#{r.campus.id}"}
                phx-submit="save_campus"
                class="mt-2 grid gap-2 sm:grid-cols-2"
              >
                <input type="hidden" name="campus_id" value={r.campus.id} />
                <.field
                  name="address"
                  label={gettext("Address")}
                  value={r.campus.address}
                  class="sm:col-span-2"
                />
                <.field name="city" label={gettext("City")} value={r.campus.city} />
                <.field
                  name="postal_code"
                  label={gettext("Postal code")}
                  value={r.campus.postal_code}
                />
                <.field name="latitude" label={gettext("Latitude")} value={r.campus.latitude} />
                <.field name="longitude" label={gettext("Longitude")} value={r.campus.longitude} />
                <.field name="host_name" label={gettext("Host")} value={r.campus.host_name} />
                <.field
                  name="host_phone"
                  label={gettext("Host phone")}
                  value={r.campus.host_phone}
                />
                <.field
                  name="notes"
                  label={gettext("Notes")}
                  value={r.campus.notes}
                  class="sm:col-span-2"
                />
                <button class="btn btn-sm btn-primary sm:col-span-2">{gettext("Save")}</button>
              </form>
            </details>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end
end
