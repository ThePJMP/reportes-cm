defmodule ReportesCmWeb.Admin.UsersLive do
  @moduledoc "Admin-only user management: create users, change role and campuses, (de)activate."
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

  alias ReportesCm.Accounts
  alias ReportesCm.Setup.Campus

  @roles [
    {gettext_noop("Administrator"), "admin"},
    {gettext_noop("Coordinator"), "coordinator"},
    {gettext_noop("Viewer"), "viewer"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    campuses = Campus |> Ash.read!(authorize?: false) |> Enum.sort_by(&{!&1.active, &1.name})

    {:ok,
     socket
     |> assign(campuses: campuses, error: nil, form: new_form())
     |> assign(nav_counts: ReportesCm.AdminSummary.counts())
     |> stream(:users, Accounts.list_users(socket.assigns.current_user))}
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

  defp role_options,
    do: Enum.map(@roles, fn {l, v} -> {Gettext.gettext(ReportesCmWeb.Gettext, l), v} end)

  defp role_label(role),
    do:
      Enum.find_value(role_options(), to_string(role), fn {l, v} -> v == to_string(role) && l end)

  defp role_class(:admin), do: "badge-primary"
  defp role_class(:coordinator), do: "badge-info"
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
        <p
          :if={@error}
          id="users-error"
          role="alert"
          class="rounded-lg bg-error/10 p-3 text-sm text-error"
        >
          {@error}
        </p>

        <details id="new-user" class="rounded-xl border border-base-300 p-3">
          <summary class="cursor-pointer text-sm font-medium text-primary">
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
            <fieldset class="flex flex-wrap gap-x-4 gap-y-1 text-sm">
              <legend class="mb-1 text-sm">{gettext("Campuses")}</legend>
              <label :for={c <- @campuses} class="flex items-center gap-1">
                <input
                  type="checkbox"
                  name="user[campus_ids][]"
                  value={c.id}
                  checked={c.id in List.wrap(@form[:campus_ids].value)}
                  class="checkbox checkbox-xs"
                />
                {c.name}
              </label>
            </fieldset>
            <p class="text-xs text-base-content/60">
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
          class="divide-y divide-base-300 rounded-xl border border-base-300"
        >
          <li
            :for={{id, u} <- @streams.users}
            id={id}
            class={["space-y-2 p-3 transition-opacity", !u.active && "opacity-60"]}
          >
            <div class="flex flex-wrap items-center gap-2">
              <span class="font-medium">{to_string(u.email)}</span>
              <span class={["badge badge-sm", role_class(u.role)]}>{role_label(u.role)}</span>
              <span :if={!u.active} class="badge badge-sm badge-ghost">{gettext("Inactive")}</span>
              <div class="ml-auto flex items-center gap-2">
                <form id={"user-#{u.id}-role-form"} phx-change="set_role">
                  <input type="hidden" name="user_id" value={u.id} />
                  <select
                    id={"user-#{u.id}-role"}
                    name="role"
                    aria-label={gettext("Role")}
                    class="select select-xs"
                  >
                    <option :for={{l, v} <- @role_options} value={v} selected={v == to_string(u.role)}>
                      {l}
                    </option>
                  </select>
                </form>
                <button
                  id={"user-#{u.id}-toggle-active"}
                  phx-click="toggle_active"
                  phx-value-user_id={u.id}
                  class="btn btn-xs btn-ghost"
                >
                  {if u.active, do: gettext("Deactivate"), else: gettext("Activate")}
                </button>
              </div>
            </div>
            <form
              id={"user-#{u.id}-campuses"}
              phx-change="set_campuses"
              class="flex flex-wrap gap-x-4 gap-y-1 text-sm text-base-content/70"
            >
              <input type="hidden" name="user_id" value={u.id} />
              <label :for={c <- @campuses} class="flex items-center gap-1">
                <input
                  type="checkbox"
                  name="campus_ids[]"
                  value={c.id}
                  checked={c.id in u.campus_ids}
                  class="checkbox checkbox-xs"
                />
                {c.name}
              </label>
            </form>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end
end
