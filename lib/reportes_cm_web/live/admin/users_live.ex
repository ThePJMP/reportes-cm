defmodule ReportesCmWeb.Admin.UsersLive do
  @moduledoc "Admin-only user management: create users, change role and campuses, (de)activate."
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_demo_readonly}

  alias ReportesCm.Accounts
  alias ReportesCm.Setup.Campus

  @roles [
    {gettext_noop("Administrator"), "admin"},
    {gettext_noop("Viewer"), "viewer"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    campuses = Campus |> Ash.read!(authorize?: false) |> Enum.sort_by(&{!&1.active, &1.name})
    demo? = ReportesCm.Demo.Mode.enabled?()

    # Demo: fictitious accounts only; the real table holds other visitors' identities.
    users =
      if demo?,
        do: ReportesCm.Demo.Mode.sample_users(for(c <- campuses, c.active, do: c.id)),
        else: Accounts.list_users(socket.assigns.current_user)

    {:ok,
     socket
     |> assign(campuses: campuses, error: nil, form: new_form(), demo?: demo?)
     |> assign(nav_counts: ReportesCm.AdminSummary.counts())
     |> stream(:users, users)}
  end

  @impl true
  def handle_event("create", %{"user" => params}, socket) do
    params = Map.update(params, "campus_ids", [], &clean/1)

    case Accounts.create_user(socket.assigns.current_user, params) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(error: nil, form: new_form())
         |> stream_insert(:users, user)
         |> put_flash(:info, gettext("%{email} created", email: to_string(user.email)))}

      {:error, error} ->
        {:noreply, assign(socket, error: message(error), form: to_form(params, as: :user))}
    end
  end

  def handle_event("set_role", %{"user_id" => id, "role" => role}, socket),
    do: apply_update(socket, id, %{"role" => role})

  def handle_event("set_campuses", %{"user_id" => id} = params, socket),
    do: apply_update(socket, id, %{"campus_ids" => clean(params["campus_ids"] || [])})

  def handle_event("toggle_active", %{"user_id" => id}, socket) do
    user = Enum.find(Accounts.list_users(socket.assigns.current_user), &(&1.id == id))
    apply_update(socket, id, %{"active" => user && !user.active}, user)
  end

  defp apply_update(socket, id, attrs, user \\ nil) do
    actor = socket.assigns.current_user
    user = user || Enum.find(Accounts.list_users(actor), &(&1.id == id))

    case user && Accounts.update_user(actor, user, attrs) do
      {:ok, updated} ->
        {:noreply, socket |> assign(error: nil) |> stream_insert(:users, updated)}

      {:error, error} ->
        # Re-insert the stored row so the controls snap back to the saved values.
        {:noreply, socket |> assign(error: message(error)) |> stream_insert(:users, user)}

      nil ->
        {:noreply, socket}
    end
  end

  defp clean(ids), do: Enum.reject(List.wrap(ids), &(&1 == ""))

  defp new_form, do: to_form(%{"role" => "viewer", "campus_ids" => []}, as: :user)

  defp message(error), do: error |> Ash.Error.to_ash_error() |> Exception.message()

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :campuses, :list, required: true
  attr :selected, :list, default: []
  attr :user_id, :string, default: nil

  # Searchable, scrollable campus checklist. With `user_id` it is its own phx-change
  # form (the search box stays outside it so typing never fires a change event).
  defp campus_picker(assigns) do
    ~H"""
    <div id={"#{@id}-picker"} phx-hook=".CampusFilter" class="rounded-lg bg-base-200/40 p-2">
      <div class="flex flex-wrap items-center gap-2">
        <input
          type="search"
          placeholder={gettext("Search campus")}
          aria-label={gettext("Search campus")}
          class="input input-sm min-w-40 flex-1"
        />
        <span class="text-xs text-base-content/70" aria-live="polite">
          <span data-campus-count>{length(@selected)}</span> {gettext("selected")}
        </span>
        <button type="button" data-campus-bulk="check" class="btn btn-xs btn-ghost">
          {gettext("Select shown")}
        </button>
        <button type="button" data-campus-bulk="clear" class="btn btn-xs btn-ghost">
          {gettext("Clear all")}
        </button>
      </div>
      <.campus_options {assigns} />
    </div>
    """
  end

  defp campus_options(%{user_id: nil} = assigns) do
    ~H"""
    <div class="mt-2 grid max-h-56 gap-x-2 overflow-y-auto sm:grid-cols-2 xl:grid-cols-3">
      <.campus_option :for={c <- @campuses} campus={c} name={@name} checked={c.id in @selected} />
    </div>
    """
  end

  defp campus_options(assigns) do
    ~H"""
    <form id={@id} phx-change="set_campuses" class="mt-2">
      <input type="hidden" name="user_id" value={@user_id} />
      <div class="grid max-h-56 gap-x-2 overflow-y-auto sm:grid-cols-2 xl:grid-cols-3">
        <.campus_option :for={c <- @campuses} campus={c} name={@name} checked={c.id in @selected} />
      </div>
    </form>
    """
  end

  defp campus_option(assigns) do
    ~H"""
    <label
      data-campus-name={String.downcase(@campus.name)}
      class="flex cursor-pointer items-center gap-2 rounded-md px-2 py-1 text-sm hover:bg-base-200"
    >
      <input
        type="checkbox"
        name={@name}
        value={@campus.id}
        checked={@checked}
        class="checkbox checkbox-xs"
      />
      <span class="truncate">{@campus.name}</span>
    </label>
    """
  end

  defp selected_campuses(user, campuses), do: Enum.filter(campuses, &(&1.id in user.campus_ids))

  defp campus_summary(user, campuses) do
    case length(selected_campuses(user, campuses)) do
      0 -> gettext("No campuses assigned")
      n -> ngettext("%{count} campus", "%{count} campuses", n)
    end
  end

  defp role_options,
    do: Enum.map(@roles, fn {l, v} -> {Gettext.gettext(ReportesCmWeb.Gettext, l), v} end)

  defp role_label(role),
    do:
      Enum.find_value(role_options(), to_string(role), fn {l, v} -> v == to_string(role) && l end)

  defp role_class(:admin), do: "badge-primary"
  defp role_class(_), do: "badge-ghost"

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :role_options, role_options())

    ~H"""
    <Layouts.app
      flash={@flash}
      active={:users}
      counts={@nav_counts}
      title={gettext("Users")}
      subtitle={gettext("Who can sign in, with what role and which campuses.")}
    >
      <div class="space-y-4">
        <Layouts.read_only_notice
          :if={@demo?}
          text={
            gettext(
              "These are sample accounts. Creating users and changing roles or campuses is disabled."
            )
          }
        />
        <p
          :if={@error}
          id="users-error"
          role="alert"
          class="rounded-lg bg-error/10 p-3 text-sm text-error"
        >
          {@error}
        </p>

        <fieldset disabled={@demo?} class="contents">
          <details
            id="new-user"
            phx-mounted={JS.ignore_attributes(["open"])}
            class="group rounded-xl border border-base-300 p-3"
          >
            <summary class="btn btn-sm btn-outline list-none [&::-webkit-details-marker]:hidden">
              <.icon name="hero-plus" class="size-4 transition-transform group-open:rotate-45" />
              {gettext("New user")}
            </summary>
            <.form for={@form} id="new-user-form" phx-submit="create" class="mt-3 space-y-2">
              <div class="grid gap-2 sm:grid-cols-3">
                <.input field={@form[:email]} type="email" label={gettext("Email")} required />
                <.input
                  field={@form[:password]}
                  type="password"
                  label={gettext("Password")}
                  autocomplete="new-password"
                  required
                />
                <.input
                  field={@form[:role]}
                  type="select"
                  label={gettext("Role")}
                  options={@role_options}
                />
              </div>
              <fieldset>
                <legend class="label mb-1">{gettext("Campuses")}</legend>
                <.campus_picker
                  id="new-user-campuses"
                  name="user[campus_ids][]"
                  campuses={@campuses}
                  selected={List.wrap(@form[:campus_ids].value)}
                />
              </fieldset>
              <p class="text-xs text-base-content/70">
                {gettext("No email is sent: give the user their password yourself.")}
              </p>
              <button id="create-user" class="btn btn-sm btn-primary">
                {gettext("Create user")}
              </button>
            </.form>
          </details>

          <ul
            id="users-table"
            phx-update="stream"
            class="divide-y divide-base-300 overflow-hidden rounded-xl border border-base-300 bg-base-100"
          >
            <li
              :for={{id, u} <- @streams.users}
              id={id}
              class={["p-4 transition-opacity sm:px-5", !u.active && "opacity-60"]}
            >
              <div class="flex flex-wrap items-center gap-3">
                <span
                  aria-hidden="true"
                  class="grid size-9 shrink-0 place-items-center rounded-full bg-primary/10 text-sm font-semibold text-primary uppercase"
                >
                  {u.email |> to_string() |> String.first()}
                </span>
                <div class="min-w-0 flex-1">
                  <p class="truncate font-medium">{to_string(u.email)}</p>
                  <div class="mt-0.5 flex items-center gap-1.5">
                    <span class={["badge badge-sm", role_class(u.role)]}>{role_label(u.role)}</span>
                    <span :if={!u.active} class="badge badge-sm badge-ghost">
                      {gettext("Inactive")}
                    </span>
                  </div>
                </div>
                <div class="flex items-center gap-2">
                  <form id={"user-#{u.id}-role-form"} phx-change="set_role">
                    <input type="hidden" name="user_id" value={u.id} />
                    <select
                      id={"user-#{u.id}-role"}
                      name="role"
                      aria-label={gettext("Role")}
                      class="select select-sm"
                    >
                      <option
                        :for={{l, v} <- @role_options}
                        value={v}
                        selected={v == to_string(u.role)}
                      >
                        {l}
                      </option>
                    </select>
                  </form>
                  <button
                    id={"user-#{u.id}-toggle-active"}
                    phx-click="toggle_active"
                    phx-value-user_id={u.id}
                    class="btn btn-sm btn-ghost"
                  >
                    {if u.active, do: gettext("Deactivate"), else: gettext("Activate")}
                  </button>
                </div>
              </div>

              <div class="mt-3 sm:pl-12">
                <p :if={u.role == :admin} class="text-sm text-base-content/70">
                  {gettext("All campuses")}
                </p>
                <details
                  :if={u.role != :admin}
                  id={"user-#{u.id}-campuses-details"}
                  phx-mounted={JS.ignore_attributes(["open"])}
                  class="group"
                >
                  <summary class="flex cursor-pointer list-none items-center gap-2 rounded-md text-sm text-base-content/70 hover:text-base-content [&::-webkit-details-marker]:hidden">
                    <.icon
                      name="hero-chevron-right"
                      class="size-4 shrink-0 transition-transform group-open:rotate-90"
                    />
                    <span class="font-medium">{campus_summary(u, @campuses)}</span>
                    <span class="flex flex-wrap gap-1 group-open:hidden">
                      <span
                        :for={c <- selected_campuses(u, @campuses) |> Enum.take(3)}
                        class="rounded-full bg-base-200 px-2 py-0.5 text-xs"
                      >
                        {c.name}
                      </span>
                      <span
                        :if={length(u.campus_ids) > 3}
                        class="rounded-full bg-base-200 px-2 py-0.5 text-xs"
                      >
                        +{length(u.campus_ids) - 3}
                      </span>
                    </span>
                  </summary>
                  <div class="mt-2">
                    <.campus_picker
                      id={"user-#{u.id}-campuses"}
                      name="campus_ids[]"
                      campuses={@campuses}
                      selected={u.campus_ids}
                      user_id={u.id}
                    />
                  </div>
                </details>
              </div>
            </li>
          </ul>
        </fieldset>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".CampusFilter">
          export default {
            mounted() {
              this.input = this.el.querySelector("input[type=search]")
              this.input.addEventListener("input", () => this.apply())
              this.el.addEventListener("change", () => this.count())
              this.el.querySelectorAll("[data-campus-bulk]").forEach((btn) =>
                btn.addEventListener("click", () => this.bulk(btn.dataset.campusBulk))
              )
              this.apply()
            },
            updated() { this.apply() },
            boxes() { return [...this.el.querySelectorAll("input[type=checkbox]")] },
            apply() {
              const q = this.input.value.trim().toLowerCase()
              this.el.querySelectorAll("[data-campus-name]").forEach((l) => {
                l.classList.toggle("hidden", !l.dataset.campusName.includes(q))
              })
              this.count()
            },
            count() {
              this.el.querySelector("[data-campus-count]").textContent =
                this.boxes().filter((b) => b.checked).length
            },
            bulk(kind) {
              const targets = this.boxes().filter((b) =>
                kind === "clear" ? true : !b.closest("[data-campus-name]").classList.contains("hidden")
              )
              targets.forEach((b) => (b.checked = kind === "check"))
              // One change event so phx-change (per-user form) saves the whole selection at once.
              targets[0]?.dispatchEvent(new Event("input", {bubbles: true}))
              this.count()
            }
          }
        </script>
      </div>
    </Layouts.app>
    """
  end
end
