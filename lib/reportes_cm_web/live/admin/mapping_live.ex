defmodule ReportesCmWeb.Admin.MappingLive do
  @moduledoc """
  Names (admin only): other names people use for each campus and Church Metrics
  category (in assistant questions and reports) and how each category counts in the metrics.
  """
  use ReportesCmWeb, :live_view

  require Ash.Query

  on_mount {ReportesCmWeb.LiveUserAuth, :live_demo_readonly}

  alias ReportesCm.Reports.{Mapping, Report}
  alias ReportesCm.Reports.Resolver
  alias ReportesCm.Reports.Workers.ParseReport
  alias ReportesCm.Setup

  alias ReportesCm.Setup.{
    Campus,
    Category,
    Leader,
    Leaders,
    Organization,
    SynonymSuggestion
  }

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket |> assign(q: "", show_all: false, demo?: ReportesCm.Demo.Mode.enabled?()) |> load()

    # Leaders and Review only exist while WhatsApp is on (never in demo: real phone numbers).
    if socket.assigns.live_action in [:leaders, :review] and
         (socket.assigns.demo? or not socket.assigns.nav_counts.whatsapp),
       do: {:ok, push_navigate(socket, to: ~p"/admin")},
       else: {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket),
    do:
      {:noreply,
       assign(socket, :tab, if(params["tab"] == "categories", do: "categories", else: "campuses"))}

  @impl true
  def handle_event("add_name", %{"kind" => kind, "entity" => id, "name" => name}, socket) do
    case String.trim(name) do
      "" -> {:noreply, socket}
      name -> change_names(socket, kind, id, &Enum.uniq(&1 ++ [name]))
    end
  end

  def handle_event("filter_campuses", %{"q" => q}, socket),
    do: {:noreply, socket |> assign(:q, q) |> assign_visible()}

  def handle_event("toggle_all", _, socket),
    do: {:noreply, socket |> update(:show_all, &(not &1)) |> assign_visible()}

  def handle_event("remove_name", %{"kind" => kind, "id" => id, "name" => name}, socket),
    do: change_names(socket, kind, id, &List.delete(&1, name))

  # Inbox: an unknown group name becomes an alias of a campus.
  def handle_event("assign_group", %{"name" => name, "campus_id" => id}, socket) do
    campus = Enum.find(socket.assigns.campuses, &(&1.id == id))

    with %{} <- campus,
         {:ok, _} <-
           Setup.map_campus(campus, %{aliases: Enum.uniq(campus.aliases ++ [name])},
             authorize?: false
           ) do
      n = requeue(socket.assigns.pending, &mentions?(&1, "unknown_group", "group", name))

      {:noreply,
       socket |> load() |> put_flash(:info, requeued_msg("«#{name}» → #{campus.name}", n))}
    else
      {:error, error} -> {:noreply, put_flash(socket, :error, Exception.message(error))}
      _ -> {:noreply, put_flash(socket, :error, gettext("Choose a campus"))}
    end
  end

  # Inbox: an unknown name becomes a synonym of the chosen category.
  def handle_event("assign_role", %{"label" => label, "category_id" => cat}, socket) do
    case Enum.find(socket.assigns.categories, &(&1.id == cat)) do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("Choose a category"))}

      category ->
        Setup.add_category_synonym!(category, %{synonym: label}, authorize?: false)
        n = requeue(socket.assigns.pending, &mentions_role?(&1, label))
        {:noreply, socket |> load() |> put_flash(:info, requeued_msg("«#{label}»", n))}
    end
  end

  # Approving the other campus: the report is reprocessed without the restriction.
  def handle_event("approve_other_campus", %{"id" => id}, socket) do
    if report = Enum.find(socket.assigns.other_campus, &(&1.id == id)) do
      Ash.update!(report, %{status: :received, review: %{"allow_other_campus" => true}},
        authorize?: false
      )

      Oban.insert!(ParseReport.new(%{report_id: report.id}))
    end

    {:noreply, load(socket)}
  end

  # Inbox: what Claude understood and the parser didn't; approving makes it a synonym of the role.
  def handle_event(
        "approve_synonym",
        %{"suggestion_id" => id, "category_id" => cat},
        socket
      ) do
    with %{text: text} = s <- suggestion(socket, id),
         %{} = category <- Enum.find(socket.assigns.categories, &(&1.id == cat)) do
      Setup.add_category_synonym!(category, %{synonym: text}, authorize?: false)
      Ash.update!(s, %{status: :approved}, action: :resolve, authorize?: false)

      {:noreply,
       socket
       |> load()
       |> put_flash(
         :info,
         gettext("«%{text}» now counts as %{category}", text: text, category: category.name)
       )}
    else
      _ -> {:noreply, load(socket)}
    end
  end

  # A campus name the assistant could not place: approving adds it as an alias of the chosen campus.
  def handle_event(
        "approve_campus_synonym",
        %{"suggestion_id" => id, "campus_id" => campus_id},
        socket
      ) do
    with %{text: text} = s <- suggestion(socket, id),
         %{} = campus <- Enum.find(socket.assigns.campuses, &(&1.id == campus_id)),
         {:ok, _} <-
           Setup.map_campus(campus, %{aliases: Enum.uniq(campus.aliases ++ [text])},
             authorize?: false
           ) do
      Ash.update!(s, %{status: :approved}, action: :resolve, authorize?: false)

      {:noreply,
       socket
       |> load()
       |> put_flash(
         :info,
         gettext("«%{text}» now counts as %{campus}", text: text, campus: campus.name)
       )}
    else
      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, gettext("That name is already used by another campus"))}

      _ ->
        {:noreply, load(socket)}
    end
  end

  def handle_event("dismiss_synonym", %{"id" => id}, socket) do
    if s = suggestion(socket, id),
      do: Ash.update!(s, %{status: :dismissed}, action: :resolve, authorize?: false)

    {:noreply, load(socket)}
  end

  def handle_event("retry_failed", _, socket) do
    n = requeue(socket.assigns.failed, fn _ -> true end)
    {:noreply, socket |> load() |> put_flash(:info, gettext("Reprocessing %{n} report(s)", n: n))}
  end

  def handle_event("authorize_leader", %{"id" => id}, socket),
    do:
      {:noreply,
       socket
       |> set_leader(id, fn l, _opts -> Leaders.authorize(l, socket.assigns.current_user) end)
       |> load()}

  # No `load/1`: reloading the list would overwrite what is still being typed.
  def handle_event("save_leader", %{"leader_id" => id} = p, socket) do
    name = String.trim(p["name"] || "")
    attrs = %{name: if(name == "", do: nil, else: name), notes: p["notes"]}

    socket = set_leader(socket, id, &Setup.edit_leader!(&1, attrs, &2))

    # Picking a campus in the selector adds it to the list (does reload: the selector resets).
    case p["add_campus_id"] do
      campus when campus in [nil, ""] -> {:noreply, socket}
      campus -> {:noreply, socket |> change_campuses(id, &Enum.uniq(&1 ++ [campus])) |> load()}
    end
  end

  def handle_event("remove_leader_campus", %{"id" => id, "campus" => campus}, socket),
    do: {:noreply, socket |> change_campuses(id, &List.delete(&1, campus)) |> load()}

  def handle_event("merge_leader", %{"leader_id" => id, "target_id" => target_id}, socket) do
    leaders = socket.assigns.leaders
    source = Enum.find(leaders, &(&1.id == id))
    target = Enum.find(leaders, &(&1.id == target_id))

    if source && target, do: Leaders.merge(source, target, socket.assigns.current_user)
    {:noreply, load(socket)}
  end

  def handle_event("revoke_leader", %{"id" => id}, socket),
    do:
      {:noreply,
       socket
       |> set_leader(id, fn l, _opts -> Leaders.revoke(l, socket.assigns.current_user) end)
       |> load()}

  def handle_event("classify_category", %{"category_id" => id} = params, socket) do
    category = Enum.find(socket.assigns.categories, &(&1.id == id))
    metric = Enum.find([:none, :suma, :total], :none, &(to_string(&1) == params["metric"]))

    if category,
      do:
        Setup.classify_category!(
          category,
          %{metric: metric},
          authorize?: false
        )

    {:noreply, load(socket)}
  end

  defp event_label(:authorized), do: gettext("Authorized by an admin")
  defp event_label(:revoked), do: gettext("Revoked by an admin")
  defp event_label(:merged), do: gettext("Merged with another chat")
  defp event_label(:auto_attached), do: gettext("Joined by phone")

  defp change_campuses(socket, id, fun) do
    set_leader(socket, id, fn leader, opts ->
      Setup.edit_leader!(leader, %{campus_ids: fun.(leader.campus_ids)}, opts)
    end)
  end

  defp set_leader(socket, id, fun) do
    if leader = Enum.find(socket.assigns.leaders, &(&1.id == id)),
      do: fun.(leader, authorize?: false)

    socket
  end

  # Only reports with nothing published (`:needs_review`): reprocessing a partial one would duplicate records.
  defp requeue(pending, matches?) do
    for report <- pending, matches?.(report) do
      Ash.update!(report, %{status: :received}, authorize?: false)
      Oban.insert!(ParseReport.new(%{report_id: report.id}))
    end
    |> length()
  end

  defp requeued_msg(what, 0), do: gettext("%{what} saved", what: what)

  defp requeued_msg(what, n),
    do: gettext("%{what} saved; reprocessing %{n} report(s)", what: what, n: n)

  defp items(report), do: (report.review || %{})["items"] || []

  defp mentions?(report, reason, field, value),
    do: Enum.any?(items(report), &(reason in &1["reasons"] and &1[field] == value))

  defp mentions_reason?(report, reason),
    do: Enum.any?(items(report), &(reason in &1["reasons"]))

  defp mentions_role?(report, label),
    do: Enum.any?(items(report), &(label in (&1["unknown_roles"] || [])))

  # Group names / roles still unresolved with the current mapping.
  defp unresolved_groups(pending, campuses) do
    known =
      for c <- campuses, n <- [c.name | c.aliases], into: MapSet.new(), do: Resolver.normalize(n)

    for r <- pending,
        i <- items(r),
        "unknown_group" in i["reasons"],
        is_binary(i["group"]),
        not MapSet.member?(known, Resolver.normalize(i["group"])),
        uniq: true,
        do: i["group"]
  end

  defp unresolved_roles(pending, roles) do
    known =
      for r <- roles,
          n <- Resolver.role_names(r),
          into: MapSet.new(),
          do: n

    for r <- pending,
        i <- items(r),
        label <- i["unknown_roles"] || [],
        not MapSet.member?(known, Resolver.normalize(label)),
        uniq: true,
        do: label
  end

  # Campus aliases and category synonyms are edited the same way: the new list is saved at once.
  defp change_names(socket, kind, id, fun) do
    case named(socket, kind, id) do
      {entity, names} -> save_names(socket, kind, entity, fun.(names))
      nil -> {:noreply, socket}
    end
  end

  defp named(socket, "campus", id) do
    with %{} = c <- Enum.find(socket.assigns.campuses, &(&1.id == id)), do: {c, c.aliases}
  end

  defp named(socket, "category", id) do
    with %{} = c <- Enum.find(socket.assigns.categories, &(&1.id == id)), do: {c, c.synonyms}
  end

  defp named(_socket, _kind, _id), do: nil

  defp save_names(socket, "campus", campus, names) do
    case Setup.map_campus(campus, %{aliases: names}, authorize?: false) do
      {:ok, _} -> {:noreply, socket |> load() |> put_flash(:info, gettext("Saved"))}
      {:error, error} -> {:noreply, put_flash(socket, :error, Exception.message(error))}
    end
  end

  defp save_names(socket, "category", category, names) do
    Setup.set_category_synonyms!(category, %{synonyms: names}, authorize?: false)
    {:noreply, socket |> load() |> put_flash(:info, gettext("Saved"))}
  end

  # Most campuses have no other names, so the list starts with those that do; the rest are found by searching.
  @search_limit 12

  defp assign_visible(socket) do
    %{campuses: campuses, q: q, show_all: all?} = socket.assigns
    needle = Resolver.normalize(q)

    visible =
      cond do
        needle != "" ->
          campuses
          |> Enum.filter(fn c ->
            Enum.any?([c.name | c.aliases], &String.contains?(Resolver.normalize(&1), needle))
          end)
          |> Enum.take(@search_limit)

        all? ->
          campuses

        true ->
          Enum.filter(campuses, &(&1.aliases != []))
      end

    assign(socket, :visible_campuses, visible)
  end

  defp suggestion(socket, id),
    do: Enum.find(socket.assigns.synonyms ++ socket.assigns.campus_synonyms, &(&1.id == id))

  defp load(socket) do
    org = Ash.read!(Organization, authorize?: false) |> List.first()

    {campuses, categories} =
      if org do
        scoped = fn r -> r |> Ash.Query.filter(organization_id == ^org.id) end

        {Campus
         |> scoped.()
         |> Ash.Query.filter(active == true)
         |> Ash.Query.sort(:name)
         |> Ash.read!(authorize?: false),
         Category
         |> scoped.()
         |> Ash.Query.filter(active == true)
         |> Ash.Query.sort(:name)
         |> Ash.read!(authorize?: false)}
      else
        {[], []}
      end

    roles =
      for c <- categories,
          do: %{key: Mapping.category_key(c.cm_id), label: c.name, synonyms: c.synonyms}

    pending =
      if org,
        do:
          Report
          |> Ash.Query.filter(organization_id == ^org.id and status == :needs_review)
          |> Ash.read!(authorize?: false),
        else: []

    failed =
      if org,
        do:
          Report
          |> Ash.Query.filter(organization_id == ^org.id and status == :failed)
          |> Ash.read!(authorize?: false),
        else: []

    synonyms =
      if org,
        do:
          SynonymSuggestion
          |> Ash.Query.filter(organization_id == ^org.id and status == :pending)
          |> Ash.Query.sort(count: :desc)
          |> Ash.read!(authorize?: false),
        else: []

    {campus_synonyms, synonyms} = Enum.split_with(synonyms, &(&1.kind == :campus))

    leaders =
      if org,
        do:
          Leader
          |> Ash.Query.filter(organization_id == ^org.id)
          |> Ash.Query.sort(:inserted_at)
          |> Ash.read!(authorize?: false)
          |> Enum.sort_by(
            &Enum.find_index([:pending, :authorized, :revoked], fn s -> s == &1.status end)
          ),
        else: []

    assign(socket,
      nav_counts: ReportesCm.AdminSummary.counts(),
      leaders: leaders,
      failed: failed,
      synonyms: synonyms,
      campus_synonyms: campus_synonyms,
      org: org,
      campuses: campuses,
      categories: categories,
      roles: roles,
      pending: pending,
      other_campus: Enum.filter(pending, &mentions_reason?(&1, "other_campus")),
      pending_groups: unresolved_groups(pending, campuses),
      pending_roles: unresolved_roles(pending, roles)
    )
    |> assign_visible()
  end

  defp metric_options do
    [
      {"none", gettext("Doesn't count")},
      {"suma", gettext("Adds to attendance")},
      {"total", gettext("Is the total attendance")}
    ]
  end

  defp title(:leaders), do: gettext("Leaders")
  defp title(:review), do: gettext("Review")
  defp title(:config), do: gettext("Names & aliases")

  defp subtitle(:leaders), do: gettext("Who can report via WhatsApp and for which campus.")
  defp subtitle(:review), do: gettext("What the bot couldn't resolve on its own.")

  defp subtitle(:config),
    do:
      gettext(
        "How people refer to each campus and category, when asking the assistant or in a report."
      )

  attr :kind, :string, required: true
  attr :id, :string, required: true
  attr :names, :list, required: true

  # Other names as removable chips; typing one and pressing Enter saves it.
  defp names_field(assigns) do
    ~H"""
    <div id={"names-#{@kind}-#{@id}"} class="flex flex-1 flex-wrap items-center gap-1.5">
      <span :for={n <- @names} class="badge badge-soft badge-warning gap-1 pr-1">
        {n}
        <button
          type="button"
          phx-click="remove_name"
          phx-value-kind={@kind}
          phx-value-id={@id}
          phx-value-name={n}
          aria-label={gettext("Remove %{name}", name: n)}
          class="cursor-pointer rounded-full px-1 opacity-60 transition hover:bg-warning/30 hover:opacity-100"
        >
          ×
        </button>
      </span>
      <form id={"add-name-#{@kind}-#{@id}"} phx-submit="add_name" phx-hook=".ResetOnSubmit">
        <input type="hidden" name="kind" value={@kind} />
        <input type="hidden" name="entity" value={@id} />
        <input
          name="name"
          autocomplete="off"
          placeholder={gettext("+ Add")}
          aria-label={gettext("Add name")}
          class="input input-ghost input-xs w-28 bg-transparent px-1 placeholder:text-base-content/40 transition-all focus:w-48"
        />
      </form>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".ResetOnSubmit">
        export default {
          mounted() {
            this.el.addEventListener("submit", () => requestAnimationFrame(() => this.el.reset()))
          }
        }
      </script>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      active={@live_action}
      counts={@nav_counts}
      title={title(@live_action)}
      subtitle={subtitle(@live_action)}
    >
      <Layouts.read_only_notice
        :if={@demo?}
        text={gettext("Names and categories are shown for reference; editing them is disabled.")}
      />
      <fieldset disabled={@demo?} class="contents">
        <div class="space-y-8">
          <p
            :if={@live_action == :leaders and @leaders == []}
            id="leaders-empty"
            class="rounded-lg bg-base-200 p-3 text-sm"
          >
            {gettext(
              "Nobody has messaged the bot yet. Whoever messages it privately will show up here."
            )}
          </p>

          <p
            :if={
              @live_action == :review and @failed == [] and @pending_groups == [] and
                @pending_roles == [] and @other_campus == []
            }
            id="review-empty"
            class="rounded-lg bg-success/10 p-3 text-sm"
          >
            {gettext("All caught up: nothing to review.")}
          </p>

          <section :if={@live_action == :leaders and @leaders != []} id="leaders" class="space-y-3">
            <p class="text-sm text-base-content/70">
              {gettext(
                "Whoever messages the bot privately shows up here; only authorized leaders can report."
              )}
            </p>
            <ul class="divide-y divide-base-300 rounded-xl border border-base-300">
              <li :for={l <- @leaders} id={"leader-#{l.id}"} class="space-y-2 p-3">
                <form
                  id={"leader-form-#{l.id}"}
                  phx-change="save_leader"
                  class="grid gap-2 sm:grid-cols-[1fr_auto]"
                >
                  <input type="hidden" name="leader_id" value={l.id} />
                  <input
                    type="text"
                    name="name"
                    value={l.name}
                    placeholder={List.first(l.chat_ids)}
                    phx-debounce="600"
                    aria-label={gettext("Name")}
                    class="input input-sm font-medium"
                  />
                  <select
                    name="add_campus_id"
                    id={"add-campus-#{l.id}"}
                    class="select select-sm"
                    aria-label={gettext("Add campus")}
                  >
                    <option value="">{gettext("Add campus…")}</option>
                    <option :for={c <- @campuses} :if={c.id not in l.campus_ids} value={c.id}>
                      {c.name}
                    </option>
                  </select>
                  <input
                    type="text"
                    name="notes"
                    value={l.notes}
                    placeholder={gettext("Notes: phone, role, who they report to…")}
                    phx-debounce="600"
                    aria-label={gettext("Notes")}
                    class="input input-sm sm:col-span-2"
                  />
                </form>
                <div id={"leader-campuses-#{l.id}"} class="flex flex-wrap items-center gap-1">
                  <span :for={c <- @campuses} :if={c.id in l.campus_ids} class="badge badge-soft">
                    {c.name}
                    <button
                      type="button"
                      phx-click="remove_leader_campus"
                      phx-value-id={l.id}
                      phx-value-campus={c.id}
                      aria-label={gettext("Remove %{campus}", campus: c.name)}
                      class="ml-1 opacity-60 hover:opacity-100"
                    >
                      ×
                    </button>
                  </span>
                  <span
                    :if={l.campus_ids == [] and l.requested_campus_ids != []}
                    id={"leader-requested-#{l.id}"}
                    class="text-sm text-warning"
                  >
                    {gettext("Requested: %{campuses} (assigned on authorization)",
                      campuses:
                        @campuses
                        |> Enum.filter(&(&1.id in l.requested_campus_ids))
                        |> Enum.map_join(", ", & &1.name)
                    )}
                  </span>
                </div>
                <div class="flex items-center justify-between">
                  <span class="flex items-center gap-2">
                    <span
                      :if={l.phones != []}
                      id={"leader-phone-#{l.id}"}
                      class="text-sm text-base-content/70"
                    >
                      {Enum.map_join(l.phones, ", ", &"+#{&1}")}
                    </span>
                    <span :if={l.status == :pending} class="badge badge-warning">{gettext("Pending")}</span>
                    <span :if={l.status == :authorized} class="badge badge-success badge-soft">
                      {gettext("Authorized")}
                    </span>
                    <span :if={l.status == :revoked} class="badge badge-ghost">{gettext("Revoked")}</span>
                    <span
                      :if={l.last_event_action}
                      id={"leader-last-event-#{l.id}"}
                      class="text-xs text-base-content/70"
                    >
                      {event_label(l.last_event_action)} · {Calendar.strftime(
                        l.last_event_at,
                        "%Y-%m-%d %H:%M"
                      )}
                    </span>
                  </span>
                  <button
                    :if={l.status in [:pending, :revoked]}
                    phx-click="authorize_leader"
                    phx-value-id={l.id}
                    class={[
                      "btn btn-sm",
                      if(l.status == :pending, do: "btn-primary", else: "btn-soft")
                    ]}
                  >
                    {if l.status == :pending, do: gettext("Authorize"), else: gettext("Restore")}
                  </button>
                  <button
                    :if={l.status == :authorized}
                    phx-click="revoke_leader"
                    phx-value-id={l.id}
                    class="btn btn-sm btn-ghost"
                  >
                    {gettext("Revoke")}
                  </button>
                </div>
                <form
                  :if={l.status == :pending and Enum.any?(@leaders, &(&1.id != l.id))}
                  id={"merge-form-#{l.id}"}
                  phx-submit="merge_leader"
                  class="flex items-center gap-2"
                >
                  <input type="hidden" name="leader_id" value={l.id} />
                  <select
                    name="target_id"
                    class="select select-sm flex-1"
                    aria-label={gettext("Is the same as")}
                  >
                    <option :for={o <- @leaders} :if={o.id != l.id} value={o.id}>
                      {o.name || List.first(o.chat_ids)}
                    </option>
                  </select>
                  <button class="btn btn-sm btn-soft">{gettext("Same person")}</button>
                </form>
              </li>
            </ul>
          </section>

          <section
            :if={@live_action == :review and @failed != []}
            id="failed-reports"
            class="space-y-2 rounded-xl border border-error/40 bg-error/5 p-4"
          >
            <h2 class="text-lg font-semibold">{gettext("Reports that could not be processed")}</h2>
            <p class="text-sm">
              {@failed |> hd() |> Map.get(:review) |> Map.get("error")}
            </p>
            <p class="text-sm text-base-content/70">
              {gettext("%{n} report(s). Fix the cause (balance, key) and reprocess them.",
                n: length(@failed)
              )}
            </p>
            <button id="retry-failed" phx-click="retry_failed" class="btn btn-sm btn-primary">
              {gettext("Reprocess")}
            </button>
          </section>

          <section
            :if={@live_action == :review and @other_campus != []}
            id="other-campus"
            class="space-y-2 rounded-xl border border-warning/40 bg-warning/5 p-4"
          >
            <h2 class="text-lg font-semibold">{gettext("Reports from another campus")}</h2>
            <p class="text-sm">
              {gettext(
                "The leader named a campus other than the one assigned. Approve only if it is correct."
              )}
            </p>
            <div
              :for={r <- @other_campus}
              id={"other-campus-#{r.id}"}
              class="flex items-center gap-3 rounded-lg bg-base-100 p-3"
            >
              <span class="flex-1 text-sm">
                «{r.text |> String.split("\n", trim: true) |> List.first() |> String.slice(0, 80)}»
              </span>
              <button
                phx-click="approve_other_campus"
                phx-value-id={r.id}
                class="btn btn-sm btn-primary"
              >
                {gettext("Approve")}
              </button>
            </div>
          </section>

          <section
            :if={@live_action == :review and (@pending_groups != [] or @pending_roles != [])}
            id="review-inbox"
            class="space-y-3 rounded-xl border border-warning/40 bg-warning/5 p-4"
          >
            <h2 class="text-lg font-semibold">{gettext("To resolve")}</h2>
            <p class="text-sm text-base-content/70">
              {gettext(
                "Names from reports under review. Assigning them teaches the bot and the report is reprocessed."
              )}
            </p>
            <form
              :for={{name, i} <- Enum.with_index(@pending_groups)}
              id={"pending-group-#{i}"}
              phx-submit="assign_group"
              class="flex items-center gap-2"
            >
              <input type="hidden" name="name" value={name} />
              <span class="flex-1 text-sm">{gettext("Campus")} «<strong>{name}</strong>»</span>
              <select
                name="campus_id"
                aria-label={gettext("Campus")}
                class="select select-bordered select-sm"
              >
                <option value="">{gettext("Which campus is it?")}</option>
                <option :for={c <- @campuses} value={c.id}>{c.name}</option>
              </select>
              <button type="submit" class="btn btn-sm btn-primary">{gettext("Assign")}</button>
            </form>
            <form
              :for={{label, i} <- Enum.with_index(@pending_roles)}
              id={"pending-role-#{i}"}
              phx-submit="assign_role"
              class="flex items-center gap-2"
            >
              <input type="hidden" name="label" value={label} />
              <span class="flex-1 text-sm">{gettext("Role")} «<strong>{label}</strong>»</span>
              <select name="category_id" class="select select-bordered select-sm">
                <option value="">{gettext("Which category?")}</option>
                <option :for={k <- @categories} value={k.id}>{k.name}</option>
              </select>
              <button type="submit" class="btn btn-sm btn-primary">{gettext("Assign")}</button>
            </form>
          </section>

          <div :if={@live_action == :config} id="names-tabs" role="tablist" class="tabs tabs-border">
            <.link
              patch={~p"/admin/config?tab=campuses"}
              id="names-tab-campuses"
              role="tab"
              class={["tab gap-2", @tab == "campuses" && "tab-active font-semibold"]}
            >
              {gettext("Campuses")}
              <span class="badge badge-sm badge-ghost">{length(@campuses)}</span>
              <span :if={@campus_synonyms != []} class="badge badge-sm badge-primary badge-soft">
                {length(@campus_synonyms)}
              </span>
            </.link>
            <.link
              patch={~p"/admin/config?tab=categories"}
              id="names-tab-categories"
              role="tab"
              class={["tab gap-2", @tab == "categories" && "tab-active font-semibold"]}
            >
              {gettext("Categories")}
              <span class="badge badge-sm badge-ghost">{length(Category.leaves(@categories))}</span>
              <span :if={@synonyms != []} class="badge badge-sm badge-primary badge-soft">{length(
                @synonyms
              )}</span>
            </.link>
          </div>

          <section
            :if={@live_action == :config and @tab == "categories" and @synonyms != []}
            id="synonym-suggestions"
            class="space-y-3 rounded-xl border border-primary/25 bg-primary/5 p-4"
          >
            <h2 class="text-lg font-semibold">{gettext("Suggested names")}</h2>
            <p class="text-sm text-base-content/70">
              {gettext("Names that people used and were not recognized. Pick the category they mean.")}
            </p>
            <.form
              :for={s <- @synonyms}
              for={%{}}
              as={:suggestion}
              id={"synonym-#{s.id}"}
              phx-submit="approve_synonym"
              class="flex flex-wrap items-center gap-2 rounded-lg bg-base-100 p-3"
            >
              <input type="hidden" name="suggestion_id" value={s.id} />
              <span class="text-sm">
                «<strong>{s.text}</strong>» <span class="text-base-content/70">({s.count}×)</span> →
              </span>
              <select name="category_id" class="select select-sm min-w-40 flex-1" required>
                <option value="" selected={is_nil(s.category_key)} disabled>
                  {gettext("Choose a category")}
                </option>
                <option
                  :for={c <- @categories}
                  value={c.id}
                  selected={Mapping.category_key(c.cm_id) == s.category_key}
                >
                  {c.name}
                </option>
              </select>
              <button type="submit" class="btn btn-sm btn-primary">{gettext("Approve")}</button>
              <button
                type="button"
                phx-click="dismiss_synonym"
                phx-value-id={s.id}
                class="btn btn-sm btn-ghost"
              >
                {gettext("Dismiss")}
              </button>
            </.form>
          </section>

          <section
            :if={
              @live_action == :config and @tab == "campuses" and @campus_synonyms != [] and
                @campuses != []
            }
            id="campus-suggestions"
            class="space-y-3 rounded-xl border border-primary/25 bg-primary/5 p-4"
          >
            <h2 class="text-lg font-semibold">{gettext("Suggested campus names")}</h2>
            <p class="text-sm text-base-content/70">
              {gettext("Campus names the assistant could not match. Pick the campus they mean.")}
            </p>
            <.form
              :for={s <- @campus_synonyms}
              for={%{}}
              as={:suggestion}
              id={"campus-suggestion-#{s.id}"}
              phx-submit="approve_campus_synonym"
              class="flex flex-wrap items-center gap-2 rounded-lg bg-base-100 p-3"
            >
              <input type="hidden" name="suggestion_id" value={s.id} />
              <span class="text-sm">
                «<strong>{s.text}</strong>» <span class="text-base-content/70">({s.count}×)</span> →
              </span>
              <select
                name="campus_id"
                aria-label={gettext("Campus")}
                class="select select-sm min-w-40 flex-1"
                required
              >
                <option value="" selected disabled>{gettext("Choose a campus")}</option>
                <option :for={c <- @campuses} value={c.id}>{c.name}</option>
              </select>
              <button type="submit" class="btn btn-sm btn-primary">{gettext("Approve")}</button>
              <button
                type="button"
                phx-click="dismiss_synonym"
                phx-value-id={s.id}
                class="btn btn-sm btn-ghost"
              >
                {gettext("Dismiss")}
              </button>
            </.form>
          </section>

          <p
            :if={@live_action == :config and @tab == "campuses" and @campuses == []}
            id="mapping-empty"
            class="rounded-lg bg-warning/10 p-3 text-sm"
          >
            {gettext("No campuses yet. Sync with Church Metrics in the wizard.")}
          </p>

          <section
            :if={@live_action == :config and @tab == "campuses" and @campuses != []}
            id="campus-aliases"
            class="space-y-3"
          >
            <p class="text-sm text-base-content/70">
              {gettext(
                "Other names for each campus, comma-separated. Accents, spaces and case don't matter."
              )}
            </p>
            <form
              id="campus-filter"
              phx-change="filter_campuses"
              phx-submit="filter_campuses"
              class="flex items-center gap-2"
            >
              <label class="input input-sm flex-1">
                <.icon name="hero-magnifying-glass" class="size-4 opacity-50" />
                <input
                  type="search"
                  name="q"
                  value={@q}
                  autocomplete="off"
                  phx-debounce="200"
                  placeholder={gettext("Search a campus to add names…")}
                  aria-label={gettext("Search a campus")}
                  class="grow"
                />
              </label>
              <button
                id="campus-show-all"
                type="button"
                phx-click="toggle_all"
                class="btn btn-sm btn-ghost"
              >
                {if @show_all,
                  do: gettext("Only with names"),
                  else: gettext("Show all %{n}", n: length(@campuses))}
              </button>
            </form>
            <p
              :if={@visible_campuses == []}
              id="campus-none"
              class="py-4 text-sm text-base-content/70"
            >
              {if @q == "",
                do: gettext("No campus has other names yet. Search one to add."),
                else: gettext("No campus matches «%{q}».", q: @q)}
            </p>
            <ul class="grid gap-x-8 lg:grid-cols-2">
              <li
                :for={c <- @visible_campuses}
                id={"campus-#{c.id}"}
                class="flex flex-wrap items-center gap-x-3 gap-y-1 border-b border-base-300 py-1.5"
              >
                <span class="w-full shrink-0 break-words text-sm font-medium sm:w-44">{c.name}</span>
                <.names_field kind="campus" id={c.id} names={c.aliases} />
              </li>
            </ul>
          </section>

          <section
            :if={@live_action == :config and @tab == "categories" and @org}
            id="metric-categories"
            class="space-y-3"
          >
            <p class="text-sm text-base-content/70">
              {gettext(
                "Other names for each category, and whether it adds to the attendance on the map and weekly summary."
              )}
            </p>
            <div class="rounded-xl border border-base-300">
              <div class="hidden gap-4 rounded-t-xl bg-base-200/60 px-4 py-2 text-xs text-base-content/70 md:grid md:grid-cols-[10rem_1fr_16rem]">
                <span>{gettext("Category")}</span>
                <span>{gettext("Also called")}</span>
                <span>{gettext("How it counts")}</span>
              </div>
              <ul class="divide-y divide-base-300">
                <li
                  :for={c <- Category.leaves(@categories)}
                  id={"metric-category-#{c.id}"}
                  class="grid gap-x-4 gap-y-2 px-4 py-2.5 md:grid-cols-[10rem_1fr_16rem] md:items-center"
                >
                  <span class="text-sm font-medium">{c.name}</span>
                  <.names_field kind="category" id={c.id} names={c.synonyms} />
                  <form
                    :if={c.format != "currency"}
                    id={"metric-form-#{c.id}"}
                    phx-change="classify_category"
                    class="flex flex-col gap-1"
                  >
                    <input type="hidden" name="category_id" value={c.id} />
                    <select
                      name="metric"
                      aria-label={gettext("How it counts")}
                      class="select select-sm w-full"
                    >
                      <option
                        :for={{value, label} <- metric_options()}
                        value={value}
                        selected={to_string(ReportesCm.Metrics.bucket(c) || :none) == value}
                      >
                        {label}
                      </option>
                    </select>
                  </form>
                  <span :if={c.format == "currency"} class="text-xs text-base-content/70">
                    {gettext("Money: never adds to attendance")}
                  </span>
                </li>
              </ul>
            </div>
          </section>
        </div>
      </fieldset>
    </Layouts.app>
    """
  end
end
