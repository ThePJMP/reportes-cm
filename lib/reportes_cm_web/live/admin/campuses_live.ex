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
  # Health state (CM operational report) → {color, presentation label}; same wording as the
  # Overview and the campus page (never the raw classification).
  @health %{
    deteriorating: {"#a8501a", gettext_noop("Declining attendance")},
    watch: {"#b87a12", gettext_noop("Worth monitoring")},
    incomplete: {"#6f7d88", gettext_noop("Limited history")},
    recovering: {"#1e6f78", gettext_noop("Recovering")},
    strong: {"#4a7c4e", gettext_noop("Positive trend")},
    improving: {"#4a7c4e", gettext_noop("Positive trend")},
    stable: {"#6f7d88", gettext_noop("Stable")},
    no_history: {"#6f7d88", gettext_noop("Limited history")}
  }
  @no_report {"#9aa5ad", gettext_noop("No attendance record")}

  # Status filters group the existing classifications; "no_record" is derived from the selected
  # week (no attendance recorded then), not from the campus's history.
  @groups [
    {"attention", gettext_noop("Needs attention"), [:deteriorating, :watch]},
    {"positive", gettext_noop("Positive trend"), [:strong, :improving]},
    {"stable", gettext_noop("Stable"), [:stable]},
    {"recovering", gettext_noop("Recovering"), [:recovering]},
    {"no_record", gettext_noop("No attendance record"), [:no_record]},
    {"limited", gettext_noop("Insufficient history or incomplete records"),
     [:incomplete, :no_history]}
  ]

  @impl true
  def mount(_params, _session, socket),
    do:
      {:ok,
       socket
       |> assign(
         q: "",
         filter: "active",
         status: "all",
         mode: "markers",
         week: nil,
         metric: :asistencia,
         metric_options: []
       )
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

  def handle_event("filter", params, socket) do
    {:noreply,
     socket
     |> assign(
       q: params["q"] || "",
       filter: params["filter"] || "active",
       status: valid_status(params["status"])
     )
     |> refilter()
     |> push_markers()}
  end

  def handle_event("mode", %{"mode" => m}, socket) when m in ~w(markers heatmap),
    do: {:noreply, socket |> assign(mode: m) |> push_markers()}

  def handle_event("no_report", _, socket),
    do:
      {:noreply,
       socket
       |> assign(q: "", filter: "active", status: "no_record")
       |> refilter()
       |> push_markers()}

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

  defp valid_status(s),
    do: if(s in Enum.map(@groups, &elem(&1, 0)), do: s, else: "all")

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
      for r <- rows do
        st = status(weeks[r.campus.cm_id] || [], week, metric)
        r |> Map.put(:reported?, st.reported?) |> Map.put(:status, st)
      end

    counted = Enum.filter(categories, &Metrics.bucket/1)

    assign(socket,
      metric_options: [{"Total", :asistencia} | Enum.map(counted, &{&1.name, &1.cm_id})],
      org: org,
      rows: rows,
      mondays: mondays,
      week: week,
      unreported: Enum.count(rows, &(&1.campus.active and not &1.reported?)),
      active_count: Enum.count(rows, & &1.campus.active),
      nav_counts: ReportesCm.AdminSummary.counts()
    )
    |> refilter()
  end

  # One filtered list feeds both the list and the map.
  defp refilter(socket) do
    %{rows: rows, q: q, filter: f, status: st} = socket.assigns
    shown = visible(rows, q, f, st)

    top =
      shown |> Enum.map(& &1.status.value) |> Enum.filter(&is_number/1) |> Enum.max(fn -> 0 end)

    markers =
      for %{campus: c, status: s} <- shown,
          c.active,
          c.latitude && c.longitude,
          do: marker(c, s, top)

    assign(socket, shown: shown, markers: markers)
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

  # What one campus shows for the selected week and metric (the list and the map agree).
  defp status(weeks, week, metric) do
    current = Enum.find(weeks, &(&1.monday == week))

    {key, {color, state}} =
      if current do
        upto = Enum.filter(weeks, &(Date.compare(&1.monday, week) != :gt))
        health = Metrics.campus(upto).health
        {health, @health |> Map.get(health, @no_report) |> translate_state()}
      else
        {:no_record, translate_state(@no_report)}
      end

    %{
      key: key,
      reported?: current != nil,
      value: current && Metrics.value(current, metric),
      color: color,
      state: state
    }
  end

  # Bubble area follows the value relative to the largest one shown, so big networks stay legible.
  defp marker(c, st, top) do
    %{
      name: c.name,
      lat: c.latitude,
      lng: c.longitude,
      detail: [c.address, c.city] |> Enum.reject(&is_nil/1) |> Enum.join(", "),
      value: st.value,
      color: st.color,
      state: st.state,
      # Heatmap intensity: recorded value relative to the largest shown. nil (no record) is
      # left out of the heatmap; an explicit 0 stays 0.
      weight: st.value && if(top > 0, do: st.value / top, else: 0),
      radius:
        if(st.value && st.value > 0 && top > 0, do: 5 + 11 * :math.sqrt(st.value / top), else: 7)
    }
  end

  defp push_markers(socket),
    do:
      push_event(socket, "markers", %{
        markers: socket.assigns.markers,
        mode: socket.assigns.mode
      })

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

  defp visible(rows, q, filter, status) do
    q = ReportesCm.Reports.Resolver.normalize(q)
    keys = status_keys(status)

    Enum.filter(rows, fn %{campus: c, leaders: leaders, users: users} = row ->
      matches? = q == "" or String.contains?(ReportesCm.Reports.Resolver.normalize(c.name), q)

      matches? and (keys == :all or row.status.key in keys) and
        case filter do
          "active" -> c.active
          "inactive" -> not c.active
          "no_location" -> c.active and (is_nil(c.latitude) or is_nil(c.longitude))
          "no_leader" -> c.active and leaders == [] and users == []
          _ -> true
        end
    end)
  end

  defp status_keys(status) do
    Enum.find_value(@groups, :all, fn {k, _, keys} -> k == status && keys end)
  end

  defp group_count(rows, keys), do: Enum.count(rows, &(&1.status.key in keys))

  # Text/background pair with AA contrast for each state colour.
  defp chip("#a8501a"), do: "bg-[#f6e3d6] text-[#7a3a12]"
  defp chip("#b87a12"), do: "bg-[#faf0d9] text-[#7d5209]"
  defp chip("#4a7c4e"), do: "bg-[#e6f0e4] text-[#36603a]"
  defp chip("#1e6f78"), do: "bg-[#e1f0f1] text-[#14545b]"
  defp chip(_), do: "bg-[#eceff0] text-[#4a5a66]"

  defp fmt(nil), do: "—"
  defp fmt(n) when is_float(n), do: n |> round() |> Integer.to_string()
  defp fmt(n), do: to_string(n)

  defp days, do: Enum.map(@days, &Gettext.gettext(ReportesCmWeb.Gettext, &1))

  defp legend,
    do:
      (Map.values(@health) ++ [@no_report])
      |> Enum.map(&translate_state/1)
      |> Enum.uniq()
      |> Enum.sort_by(&elem(&1, 1))

  defp metric_label(options, metric),
    do: Enum.find_value(options, "Total", fn {label, key} -> key == metric && label end)

  defp time_label(nil), do: gettext("No schedule")

  defp time_label(t),
    do: "#{Enum.at(days(), t.day_of_week)} #{String.slice(t.time_of_day || "", 0, 5)}"

  @impl true
  def render(assigns) do
    demo? = ReportesCm.Demo.Mode.enabled?()
    base = visible(assigns.rows, assigns.q, assigns.filter, "all")

    assigns =
      assign(assigns,
        admin?: !demo?,
        groups:
          for(
            {k, label, keys} <- @groups,
            do: {k, Gettext.gettext(ReportesCmWeb.Gettext, label), group_count(base, keys)}
          )
      )

    ~H"""
    <Layouts.app flash={@flash} active={:campuses} counts={@nav_counts} wide>
      <header class="flex flex-wrap items-end justify-between gap-3">
        <div class="space-y-1">
          <h1 class="font-serif text-3xl font-medium tracking-tight">{gettext("Campuses")}</h1>
          <p :if={@week} id="campuses-period" class="text-sm text-base-content/70">
            {gettext("Week of %{date}", date: week_label(@week))}
          </p>
        </div>
        <%!-- Page-level administration: never rendered for demo visitors --%>
        <div :if={@admin?} id="campus-admin" class="flex items-center gap-2">
          <button id="sync-campuses" phx-click="sync" class="btn btn-sm btn-soft">
            <.icon name="hero-arrow-path" class="size-4" /> {gettext("Sync now")}
          </button>
          <button
            :if={@org}
            id="new-campus-toggle"
            type="button"
            phx-click={JS.toggle(to: "#new-campus")}
            class="btn btn-sm btn-primary"
          >
            <.icon name="hero-plus" class="size-4" /> {gettext("New campus")}
          </button>
        </div>
      </header>

      <section
        :if={@admin? and @org}
        id="new-campus"
        class="hidden rounded-xl border border-base-300 bg-base-100 p-4"
      >
        <h2 class="text-sm font-semibold">{gettext("New campus")}</h2>
        <p class="text-sm text-base-content/70">
          {gettext(
            "Created here and pushed to Church Metrics; whatever changes there arrives on sync."
          )}
        </p>
        <form
          id="new-campus-form"
          phx-submit="create_campus"
          class="mt-3 grid gap-3 sm:grid-cols-[2fr_1fr_1fr_auto] sm:items-end"
        >
          <label class="flex flex-col gap-1 text-sm">
            {gettext("Name")}
            <input
              type="text"
              name="campus[name]"
              required
              maxlength="80"
              placeholder="GP 101 SM 22"
              class="input input-sm w-full"
            />
          </label>
          <label class="flex flex-col gap-1 text-sm">
            {gettext("Meeting day")}
            <select name="campus[day_of_week]" class="select select-sm w-full">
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
              class="input input-sm w-full"
            />
          </label>
          <button class="btn btn-sm btn-primary">{gettext("Create in Church Metrics")}</button>
        </form>
      </section>

      <p :if={@rows == []} id="campuses-empty" class="rounded-lg bg-base-200 p-3 text-sm">
        {gettext("No campuses yet. Create one here or press «Sync now» to bring in Church Metrics'.")}
      </p>

      <section :if={@rows != []} id="campus-explore" class="space-y-4">
        <div class="space-y-2">
          <div class="grid grid-cols-2 gap-2 sm:grid-cols-4 lg:grid-cols-[minmax(0,1.6fr)_repeat(4,minmax(0,1fr))]">
            <form id="campus-filter" phx-change="filter" phx-submit="filter" class="contents">
              <input
                type="search"
                name="q"
                value={@q}
                placeholder={gettext("Search campuses…")}
                phx-debounce="300"
                aria-label={gettext("Search campuses")}
                class="input input-sm col-span-2 w-full sm:col-span-4 lg:col-span-1"
              />
              <select name="filter" aria-label={gettext("Show")} class="select select-sm w-full">
                <option value="active" selected={@filter == "active"}>{gettext("Active")}</option>
                <option value="inactive" selected={@filter == "inactive"}>
                  {gettext("Inactive")}
                </option>
                <option value="all" selected={@filter == "all"}>{gettext("All")}</option>
                <option :if={@admin?} value="no_location" selected={@filter == "no_location"}>
                  {gettext("No location")}
                </option>
                <option :if={@admin?} value="no_leader" selected={@filter == "no_leader"}>
                  {gettext("No leader")}
                </option>
              </select>
              <select
                id="status-select"
                name="status"
                aria-label={gettext("Status")}
                class="select select-sm w-full"
              >
                <option value="all" selected={@status == "all"}>
                  {gettext("All statuses")} ({length(base_rows(@rows, @q, @filter))})
                </option>
                <option :for={{k, label, n} <- @groups} value={k} selected={@status == k}>
                  {label} ({n})
                </option>
              </select>
            </form>
            <form id="map-controls" phx-change="map" class="contents">
              <select name="week" aria-label={gettext("Week")} class="select select-sm w-full">
                <option :for={m <- @mondays} value={Date.to_iso8601(m)} selected={m == @week}>
                  {gettext("Week of %{date}", date: week_label(m))}
                </option>
              </select>
              <select name="metric" aria-label={gettext("Category")} class="select select-sm w-full">
                <option
                  :for={{label, key} <- @metric_options}
                  value={key}
                  selected={key == @metric}
                >
                  {label}
                </option>
              </select>
            </form>
          </div>
          <button
            :if={@unreported > 0}
            id="unreported"
            type="button"
            phx-click="no_report"
            class="text-xs font-medium text-primary underline-offset-2 hover:underline"
          >
            {gettext("%{n} of %{total} without a report", n: @unreported, total: @active_count)}
          </button>
        </div>

        <div :if={@markers != []} id="campus-map-wrap" class="space-y-2">
          <div class="flex items-center justify-between gap-2">
            <div
              id="map-mode"
              role="group"
              aria-label={gettext("Map mode")}
              class="join"
            >
              <button
                :for={
                  {m, label} <- [{"markers", gettext("Campuses")}, {"heatmap", gettext("Heatmap")}]
                }
                id={"mode-#{m}"}
                type="button"
                phx-click="mode"
                phx-value-mode={m}
                aria-pressed={to_string(@mode == m)}
                class={["btn btn-sm join-item", @mode == m && "btn-primary"]}
              >
                {label}
              </button>
            </div>
            <p class="text-xs text-base-content/70">
              {gettext("%{n} of %{total} campuses have a location.",
                n: length(@markers),
                total: length(@shown)
              )}
            </p>
          </div>
          <div class="relative">
            <%!-- phx-update="ignore": Leaflet manages its own DOM; changes arrive via push_event --%>
            <div
              id="campus-map"
              phx-hook="CampusMap"
              phx-update="ignore"
              data-markers={Jason.encode!(@markers)}
              data-mode={@mode}
              data-carto-key={Application.get_env(:reportes_cm, :carto_basemap_key)}
              class="h-72 w-full overflow-hidden rounded-xl border border-base-300 sm:h-96"
            >
            </div>
            <%!-- Bottom-left: clear of the zoom control (top-left) and the attribution (bottom-right) --%>
            <details
              id="map-legend"
              open
              class="absolute bottom-3 left-3 z-[500] max-w-[60%] rounded-lg bg-white text-xs text-neutral-800 shadow-md"
            >
              <summary class="cursor-pointer select-none list-none px-2.5 py-1.5 font-medium">
                <%= if @mode == "heatmap" do %>
                  {metric_label(@metric_options, @metric)}
                <% else %>
                  {gettext("Status")}
                <% end %>
              </summary>
              <%= if @mode == "heatmap" do %>
                <div class="space-y-1 px-2.5 pb-2">
                  <div
                    class="h-2 w-28 rounded-full"
                    style="background:linear-gradient(to right,#2c7bb6,#abd9e9,#ffffbf,#fdae61,#d7191c)"
                  >
                  </div>
                  <div class="flex justify-between text-[11px] text-neutral-600">
                    <span>{gettext("Low")}</span><span>{gettext("High")}</span>
                  </div>
                  <p class="text-[11px] text-neutral-600">{gettext("Recorded value, not health")}</p>
                </div>
              <% else %>
                <ul class="space-y-1 px-2.5 pb-2">
                  <li :for={{color, label} <- legend()} class="flex items-center gap-1.5">
                    <span
                      class="inline-block size-2.5 shrink-0 rounded-full"
                      style={"background:#{color}"}
                    ></span>
                    {label}
                  </li>
                </ul>
              <% end %>
            </details>
          </div>
        </div>

        <p :if={@markers == []} id="map-empty" class="rounded-lg bg-base-200 p-3 text-sm">
          {gettext("No campus with a location matches the filters.")}
        </p>

        <p :if={@shown == []} id="campuses-none" class="rounded-lg bg-base-200 p-3 text-sm">
          {gettext("No campus matches the filter.")}
        </p>

        <ul
          :if={@shown != []}
          id="campuses"
          class="divide-y divide-base-300 rounded-xl border border-base-300 bg-base-100"
        >
          <li :for={r <- @shown} id={"campus-row-#{r.campus.id}"} class="group relative">
            <div class="grid grid-cols-[minmax(0,1fr)_auto_2rem] items-center gap-x-3 gap-y-1 px-4 py-3 transition group-hover:bg-base-200/70 sm:grid-cols-[minmax(0,1.6fr)_minmax(0,1.2fr)_4rem_minmax(0,1fr)_2rem]">
              <div class="min-w-0">
                <.link
                  navigate={~p"/admin/campuses/#{r.campus.name}"}
                  class="block truncate font-semibold after:absolute after:inset-0 hover:text-primary focus-visible:outline-2 focus-visible:outline-primary"
                >
                  {r.campus.name}
                </.link>
                <p class="truncate text-xs text-base-content/70">
                  {time_label(r.time)}
                  <span :if={!r.campus.active}>· {gettext("Inactive")}</span>
                </p>
              </div>
              <span class="order-last col-span-3 w-fit sm:order-none sm:col-span-1">
                <span class={["rounded-full px-2.5 py-0.5 text-xs font-medium", chip(r.status.color)]}>
                  {r.status.state}
                </span>
              </span>
              <span class="text-right font-semibold tabular-nums">{fmt(r.status.value)}</span>
              <span class="hidden truncate text-sm text-base-content/70 sm:block">
                {if r.status.reported?,
                  do: gettext("Recorded this week"),
                  else: gettext("No attendance record")}
              </span>
              <%= if @admin? do %>
                <details
                  id={"campus-menu-#{r.campus.id}"}
                  class="dropdown dropdown-end relative z-10"
                  phx-click-away={JS.remove_attribute("open", to: "#campus-menu-#{r.campus.id}")}
                >
                  <summary
                    class="btn btn-ghost btn-sm btn-square list-none"
                    aria-label={gettext("Actions for %{campus}", campus: r.campus.name)}
                  >
                    <.icon name="hero-ellipsis-vertical" class="size-5" />
                  </summary>
                  <ul class="dropdown-content menu z-20 w-52 rounded-xl border border-base-300 bg-base-100 p-1 shadow-lg">
                    <li>
                      <button
                        id={"edit-#{r.campus.id}"}
                        type="button"
                        phx-click={
                          JS.toggle(to: "#campus-edit-#{r.campus.id}")
                          |> JS.remove_attribute("open", to: "#campus-menu-#{r.campus.id}")
                        }
                      >
                        <.icon name="hero-pencil-square" class="size-4" /> {gettext("Edit details")}
                      </button>
                    </li>
                    <li :if={r.campus.active}>
                      <button
                        id={"deactivate-#{r.campus.id}"}
                        type="button"
                        phx-click="deactivate_campus"
                        phx-value-id={r.campus.id}
                        data-confirm={
                          gettext("Deactivate %{campus} in Church Metrics too?",
                            campus: r.campus.name
                          )
                        }
                        class="text-error"
                      >
                        <.icon name="hero-no-symbol" class="size-4" /> {gettext("Deactivate")}
                      </button>
                    </li>
                  </ul>
                </details>
              <% else %>
                <.icon
                  name="hero-chevron-right"
                  class="size-4 justify-self-end text-base-content/60"
                />
              <% end %>
            </div>

            <div :if={@admin?} class="space-y-1 px-4 pb-3 text-sm text-base-content/70">
              <p>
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
              <div id={"campus-edit-#{r.campus.id}"} class="hidden space-y-2 pt-2">
                <p>{r.campus.cm_timezone || gettext("no time zone")}</p>
                <p :if={r.campus.aliases != []}>
                  {gettext("Aliases")}: {Enum.join(r.campus.aliases, ", ")}
                </p>
                <p :if={r.campus.address || r.campus.host_name}>
                  {[
                    r.campus.address,
                    r.campus.city,
                    r.campus.postal_code && "#{gettext("ZIP")} #{r.campus.postal_code}"
                  ]
                  |> Enum.reject(&is_nil/1)
                  |> Enum.join(", ")}
                  <span :if={r.campus.host_name}>· {gettext("Host")}: {r.campus.host_name}</span>
                </p>
                <form
                  id={"campus-form-#{r.campus.id}"}
                  phx-submit="save_campus"
                  class="grid gap-3 rounded-xl border border-base-300 bg-base-200/60 p-3 sm:grid-cols-2"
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
              </div>
            </div>
          </li>
        </ul>
      </section>
    </Layouts.app>
    """
  end

  defp base_rows(rows, q, filter), do: visible(rows, q, filter, "all")
end
