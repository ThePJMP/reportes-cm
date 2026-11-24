defmodule ReportesCmWeb.Admin.MappingLive do
  @moduledoc """
  Mapeo (solo admin): alias de cada campus (cómo lo nombran en los reportes) y roles
  → categorías de Church Metrics. Sin esto el resolver marca todo como revisión.
  """
  use ReportesCmWeb, :live_view

  require Ash.Query

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

  alias ReportesCm.Reports.Report
  alias ReportesCm.Reports.Resolver
  alias ReportesCm.Reports.Workers.ParseReport
  alias ReportesCm.Setup

  alias ReportesCm.Setup.{
    Campus,
    Category,
    Leader,
    Leaders,
    Organization,
    RoleMapping,
    SynonymSuggestion
  }

  @impl true
  def mount(_params, _session, socket), do: {:ok, load(socket)}

  @impl true
  def handle_event("save_aliases", %{"campus" => %{"id" => id, "aliases" => text}}, socket) do
    campus = Enum.find(socket.assigns.campuses, &(&1.id == id))

    if campus do
      Setup.map_campus!(campus, %{aliases: split(text)}, authorize?: false)
      {:noreply, socket |> load() |> put_flash(:info, "Alias de #{campus.name} guardados")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("add_role", %{"role" => p}, %{assigns: %{org: org}} = socket) do
    label = String.trim(p["label"])
    key = slug(label)

    result =
      if key == "" or p["category_id"] in [nil, ""],
        do: :invalid,
        else:
          Setup.create_role_mapping(
            %{
              organization_id: org.id,
              key: key,
              label: label,
              synonyms: split(p["synonyms"]),
              category_id: p["category_id"]
            },
            authorize?: false
          )

    case result do
      {:ok, _} -> {:noreply, socket |> load() |> put_flash(:info, "Rol agregado")}
      _ -> {:noreply, put_flash(socket, :error, "Indica un nombre y una categoría (sin repetir)")}
    end
  end

  # Bandeja: un nombre de grupo desconocido pasa a ser alias de un campus.
  def handle_event("assign_group", %{"name" => name, "campus_id" => id}, socket) do
    campus = Enum.find(socket.assigns.campuses, &(&1.id == id))

    if campus do
      Setup.map_campus!(campus, %{aliases: Enum.uniq(campus.aliases ++ [name])},
        authorize?: false
      )

      n = requeue(socket.assigns.pending, &mentions?(&1, "unknown_group", "group", name))

      {:noreply,
       socket |> load() |> put_flash(:info, requeued_msg("«#{name}» → #{campus.name}", n))}
    else
      {:noreply, put_flash(socket, :error, "Elige un campus")}
    end
  end

  # Bandeja: un rol desconocido se crea apuntando a la categoría elegida.
  def handle_event("assign_role", %{"label" => label, "category_id" => cat}, socket) do
    result =
      if cat == "",
        do: :invalid,
        else:
          Setup.create_role_mapping(
            %{
              organization_id: socket.assigns.org.id,
              key: slug(label),
              label: label,
              synonyms: [],
              category_id: cat
            },
            authorize?: false
          )

    case result do
      {:ok, _} ->
        n = requeue(socket.assigns.pending, &mentions_role?(&1, label))
        {:noreply, socket |> load() |> put_flash(:info, requeued_msg("Rol «#{label}»", n))}

      _ ->
        {:noreply, put_flash(socket, :error, "Elige una categoría (o el rol ya existe)")}
    end
  end

  # Aprobar el campus ajeno: se reprocesa sin la restricción para ese reporte.
  def handle_event("approve_other_campus", %{"id" => id}, socket) do
    if report = Enum.find(socket.assigns.other_campus, &(&1.id == id)) do
      Ash.update!(report, %{status: :received, review: %{"allow_other_campus" => true}},
        authorize?: false
      )

      Oban.insert!(ParseReport.new(%{report_id: report.id}))
    end

    {:noreply, load(socket)}
  end

  # Bandeja: lo que Claude entendió y el parser no; al aprobar pasa a ser sinónimo del rol.
  def handle_event("approve_synonym", %{"id" => id}, socket) do
    with %{role_key: key, text: text} = s <- suggestion(socket, id),
         %{} = role <- Enum.find(socket.assigns.roles, &(&1.key == key)) do
      Setup.add_role_synonym!(role, %{synonym: text}, authorize?: false)
      Ash.update!(s, %{status: :approved}, action: :resolve, authorize?: false)

      {:noreply,
       socket |> load() |> put_flash(:info, "«#{text}» ahora cuenta como #{role.label}")}
    else
      _ -> {:noreply, load(socket)}
    end
  end

  def handle_event("dismiss_synonym", %{"id" => id}, socket) do
    if s = suggestion(socket, id),
      do: Ash.update!(s, %{status: :dismissed}, action: :resolve, authorize?: false)

    {:noreply, load(socket)}
  end

  def handle_event("retry_failed", _, socket) do
    n = requeue(socket.assigns.failed, fn _ -> true end)
    {:noreply, socket |> load() |> put_flash(:info, "Se reprocesan #{n} reporte(s)")}
  end

  def handle_event("authorize_leader", %{"id" => id}, socket),
    do: {:noreply, socket |> set_leader(id, &Setup.authorize_leader!/2) |> load()}

  # Sin `load/1`: recargar la lista pisaría lo que se sigue escribiendo.
  def handle_event("save_leader", %{"leader_id" => id} = p, socket) do
    campus_id = if p["campus_id"] in [nil, ""], do: nil, else: p["campus_id"]
    name = String.trim(p["name"] || "")
    attrs = %{name: if(name == "", do: nil, else: name), notes: p["notes"], campus_id: campus_id}

    {:noreply, set_leader(socket, id, &Setup.edit_leader!(&1, attrs, &2))}
  end

  def handle_event("merge_leader", %{"leader_id" => id, "target_id" => target_id}, socket) do
    leaders = socket.assigns.leaders
    source = Enum.find(leaders, &(&1.id == id))
    target = Enum.find(leaders, &(&1.id == target_id))

    if source && target, do: Leaders.merge(source, target)
    {:noreply, load(socket)}
  end

  def handle_event("revoke_leader", %{"id" => id}, socket),
    do: {:noreply, socket |> set_leader(id, &Setup.revoke_leader!/2) |> load()}

  def handle_event("classify_category", %{"category_id" => id} = params, socket) do
    category = Enum.find(socket.assigns.categories, &(&1.id == id))
    metric = Enum.find([:none, :suma, :total], :none, &(to_string(&1) == params["metric"]))

    if category,
      do:
        Setup.classify_category!(
          category,
          %{metric: metric, supervision: params["supervision"] == "true"},
          authorize?: false
        )

    {:noreply, load(socket)}
  end

  def handle_event("delete_role", %{"id" => id}, socket) do
    role = Enum.find(socket.assigns.roles, &(&1.id == id))
    if role, do: Ash.destroy!(role, authorize?: false)
    {:noreply, load(socket)}
  end

  defp set_leader(socket, id, fun) do
    if leader = Enum.find(socket.assigns.leaders, &(&1.id == id)),
      do: fun.(leader, authorize?: false)

    socket
  end

  # Solo reportes sin nada publicado (`:needs_review`): reprocesar uno parcial duplicaría registros.
  defp requeue(pending, matches?) do
    for report <- pending, matches?.(report) do
      Ash.update!(report, %{status: :received}, authorize?: false)
      Oban.insert!(ParseReport.new(%{report_id: report.id}))
    end
    |> length()
  end

  defp requeued_msg(what, 0), do: "#{what} guardado"
  defp requeued_msg(what, n), do: "#{what} guardado; se reprocesan #{n} reporte(s)"

  defp items(report), do: (report.review || %{})["items"] || []

  defp mentions?(report, reason, field, value),
    do: Enum.any?(items(report), &(reason in &1["reasons"] and &1[field] == value))

  defp mentions_reason?(report, reason),
    do: Enum.any?(items(report), &(reason in &1["reasons"]))

  defp mentions_role?(report, label),
    do: Enum.any?(items(report), &(label in (&1["unknown_roles"] || [])))

  # Nombres de grupo / roles que siguen sin resolver con el mapeo actual.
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
          n <- [r.key, r.label | r.synonyms],
          into: MapSet.new(),
          do: Resolver.normalize(n)

    for r <- pending,
        i <- items(r),
        label <- i["unknown_roles"] || [],
        not MapSet.member?(known, Resolver.normalize(label)),
        uniq: true,
        do: label
  end

  defp split(text),
    do: (text || "") |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

  # Clave estable para el esquema de Claude: minúsculas, sin acentos, a-z0-9_.
  defp slug(label) do
    label
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "_")
    |> String.trim("_")
  end

  defp suggestion(socket, id), do: Enum.find(socket.assigns.synonyms, &(&1.id == id))

  defp load(socket) do
    org = Ash.read!(Organization, authorize?: false) |> List.first()

    {campuses, categories, roles} =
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
         |> Ash.read!(authorize?: false),
         RoleMapping
         |> scoped.()
         |> Ash.Query.sort(:label)
         |> Ash.Query.load(:category)
         |> Ash.read!(authorize?: false)}
      else
        {[], [], []}
      end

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
      org: org,
      campuses: campuses,
      categories: categories,
      roles: roles,
      pending: pending,
      other_campus: Enum.filter(pending, &mentions_reason?(&1, "other_campus")),
      pending_groups: unresolved_groups(pending, campuses),
      pending_roles: unresolved_roles(pending, roles)
    )
  end

  defp metric_options do
    [
      {"none", "No cuenta"},
      {"suma", "Suma a la asistencia"},
      {"total", "Es la asistencia total"}
    ]
  end

  defp title(:leaders), do: "Líderes"
  defp title(:review), do: "Revisión"
  defp title(:config), do: "Configuración"

  defp subtitle(:leaders), do: "Quién puede reportar por WhatsApp y de qué campus."
  defp subtitle(:review), do: "Lo que el bot no pudo resolver solo."
  defp subtitle(:config), do: "Cómo se nombran campus y roles en los reportes."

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
      <div class="space-y-8">
        <p
          :if={@live_action == :leaders and @leaders == []}
          id="leaders-empty"
          class="rounded-lg bg-base-200 p-3 text-sm"
        >
          Todavía nadie le ha escrito al bot. Quien le escriba por privado aparecerá aquí.
        </p>

        <p
          :if={
            @live_action == :review and @failed == [] and @pending_groups == [] and
              @pending_roles == [] and @other_campus == [] and @synonyms == []
          }
          id="review-empty"
          class="rounded-lg bg-success/10 p-3 text-sm"
        >
          Todo al día: no hay nada por revisar.
        </p>

        <section :if={@live_action == :leaders and @leaders != []} id="leaders" class="space-y-3">
          <p class="text-sm text-base-content/60">
            Quien le escribe al bot por privado aparece aquí; solo los autorizados pueden reportar.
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
                  aria-label="Nombre"
                  class="input input-sm font-medium"
                />
                <select name="campus_id" class="select select-sm" aria-label="Campus por defecto">
                  <option value="">Sin campus</option>
                  <option :for={c <- @campuses} value={c.id} selected={c.id == l.campus_id}>
                    {c.name}
                  </option>
                </select>
                <input
                  type="text"
                  name="notes"
                  value={l.notes}
                  placeholder="Notas: teléfono, rol, a quién reporta…"
                  phx-debounce="600"
                  aria-label="Notas"
                  class="input input-sm sm:col-span-2"
                />
              </form>
              <div class="flex items-center justify-between">
                <span class="flex items-center gap-2">
                  <span
                    :if={l.phones != []}
                    id={"leader-phone-#{l.id}"}
                    class="text-sm text-base-content/70"
                  >
                    {Enum.map_join(l.phones, ", ", &"+#{&1}")}
                  </span>
                  <span :if={l.status == :pending} class="badge badge-warning">Pendiente</span>
                  <span :if={l.status == :authorized} class="badge badge-success badge-soft">
                    Autorizado
                  </span>
                  <span :if={l.status == :revoked} class="badge badge-ghost">Revocado</span>
                </span>
                <button
                  :if={l.status in [:pending, :revoked]}
                  phx-click="authorize_leader"
                  phx-value-id={l.id}
                  class={["btn btn-sm", if(l.status == :pending, do: "btn-primary", else: "btn-soft")]}
                >
                  {if l.status == :pending, do: "Autorizar", else: "Restaurar"}
                </button>
                <button
                  :if={l.status == :authorized}
                  phx-click="revoke_leader"
                  phx-value-id={l.id}
                  class="btn btn-sm btn-ghost"
                >
                  Revocar
                </button>
              </div>
              <form
                :if={l.status == :pending and Enum.any?(@leaders, &(&1.id != l.id))}
                id={"merge-form-#{l.id}"}
                phx-submit="merge_leader"
                class="flex items-center gap-2"
              >
                <input type="hidden" name="leader_id" value={l.id} />
                <select name="target_id" class="select select-sm flex-1" aria-label="Es el mismo que">
                  <option :for={o <- @leaders} :if={o.id != l.id} value={o.id}>
                    {o.name || List.first(o.chat_ids)}
                  </option>
                </select>
                <button class="btn btn-sm btn-soft">Es el mismo</button>
              </form>
            </li>
          </ul>
        </section>

        <section
          :if={@live_action == :review and @failed != []}
          id="failed-reports"
          class="space-y-2 rounded-xl border border-error/40 bg-error/5 p-4"
        >
          <h2 class="text-lg font-semibold">Reportes que no se pudieron procesar</h2>
          <p class="text-sm">
            {@failed |> hd() |> Map.get(:review) |> Map.get("error")}
          </p>
          <p class="text-sm text-base-content/60">
            {length(@failed)} reporte(s). Corrige la causa (saldo, llave) y reprocésalos.
          </p>
          <button id="retry-failed" phx-click="retry_failed" class="btn btn-sm btn-primary">
            Reprocesar
          </button>
        </section>

        <section
          :if={@live_action == :review and @other_campus != []}
          id="other-campus"
          class="space-y-2 rounded-xl border border-warning/40 bg-warning/5 p-4"
        >
          <h2 class="text-lg font-semibold">Reportes de otro campus</h2>
          <p class="text-sm">
            El líder nombró un campus distinto al que tiene asignado. Aprueba solo si es correcto.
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
              Aprobar
            </button>
          </div>
        </section>

        <section
          :if={@live_action == :review and (@pending_groups != [] or @pending_roles != [])}
          id="review-inbox"
          class="space-y-3 rounded-xl border border-warning/40 bg-warning/5 p-4"
        >
          <h2 class="text-lg font-semibold">Por resolver</h2>
          <p class="text-sm text-base-content/60">
            Nombres de reportes en revisión. Al asignarlos se aprenden y el reporte se reprocesa.
          </p>
          <form
            :for={{name, i} <- Enum.with_index(@pending_groups)}
            id={"pending-group-#{i}"}
            phx-submit="assign_group"
            class="flex items-center gap-2"
          >
            <input type="hidden" name="name" value={name} />
            <span class="flex-1 text-sm">Campus «<strong>{name}</strong>»</span>
            <select name="campus_id" class="select select-bordered select-sm">
              <option value="">¿Qué campus es?</option>
              <option :for={c <- @campuses} value={c.id}>{c.name}</option>
            </select>
            <button type="submit" class="btn btn-sm btn-primary">Asignar</button>
          </form>
          <form
            :for={{label, i} <- Enum.with_index(@pending_roles)}
            id={"pending-role-#{i}"}
            phx-submit="assign_role"
            class="flex items-center gap-2"
          >
            <input type="hidden" name="label" value={label} />
            <span class="flex-1 text-sm">Rol «<strong>{label}</strong>»</span>
            <select name="category_id" class="select select-bordered select-sm">
              <option value="">¿A qué categoría?</option>
              <option :for={k <- @categories} value={k.id}>{k.name}</option>
            </select>
            <button type="submit" class="btn btn-sm btn-primary">Asignar</button>
          </form>
        </section>

        <section
          :if={@live_action == :review and @synonyms != []}
          id="synonym-suggestions"
          class="space-y-3 rounded-xl border border-info/40 bg-info/5 p-4"
        >
          <h2 class="text-lg font-semibold">Sinónimos sugeridos</h2>
          <p class="text-sm text-base-content/60">
            Palabras que los líderes escriben y que solo la IA supo leer. Al aprobarlas, el bot las entiende sin IA.
          </p>
          <div
            :for={s <- @synonyms}
            id={"synonym-#{s.id}"}
            class="flex items-center gap-2 rounded-lg bg-base-100 p-3"
          >
            <span class="flex-1 text-sm">
              «<strong>{s.text}</strong>» → {s.role_key}
              <span class="text-base-content/50">({s.count}×)</span>
            </span>
            <button phx-click="approve_synonym" phx-value-id={s.id} class="btn btn-sm btn-primary">
              Aprobar
            </button>
            <button phx-click="dismiss_synonym" phx-value-id={s.id} class="btn btn-sm btn-ghost">
              Descartar
            </button>
          </div>
        </section>

        <p
          :if={@live_action == :config and @campuses == []}
          id="mapping-empty"
          class="rounded-lg bg-warning/10 p-3 text-sm"
        >
          Aún no hay campus. Sincroniza con Church Metrics en el asistente.
        </p>

        <section
          :if={@live_action == :config and @campuses != []}
          id="campus-aliases"
          class="space-y-3"
        >
          <h2 class="text-lg font-semibold">Alias de campus</h2>
          <p class="text-sm text-base-content/60">
            Separados por coma. Se compara el nombre exacto (sin acentos, espacios ni mayúsculas).
          </p>
          <.form
            :for={c <- @campuses}
            for={%{}}
            as={:campus}
            id={"campus-#{c.id}"}
            phx-submit="save_aliases"
            class="flex items-end gap-2"
          >
            <input type="hidden" name="campus[id]" value={c.id} />
            <div class="flex-1">
              <label class="text-sm font-medium" for={"aliases-#{c.id}"}>{c.name}</label>
              <input
                id={"aliases-#{c.id}"}
                name="campus[aliases]"
                value={Enum.join(c.aliases, ", ")}
                placeholder="Ej. haciendas, cj haciendas"
                class="input input-bordered w-full"
              />
            </div>
            <button type="submit" class="btn btn-sm">Guardar</button>
          </.form>
        </section>

        <section :if={@live_action == :config and @org} id="metric-categories" class="space-y-3">
          <h2 class="text-lg font-semibold">Categorías → métricas</h2>
          <p class="text-sm text-base-content/70">
            Qué categorías suman a la asistencia del mapa y del resumen semanal, y cuál mide la supervisión. Las de dinero no cuentan.
          </p>
          <ul class="divide-y divide-base-300 rounded-lg border border-base-300">
            <li
              :for={c <- Enum.filter(Category.leaves(@categories), &(&1.format != "currency"))}
              id={"metric-category-#{c.id}"}
              class="flex items-center justify-between gap-3 p-3"
            >
              <span class="text-sm font-medium">{c.name}</span>
              <form
                id={"metric-form-#{c.id}"}
                phx-change="classify_category"
                class="flex items-center gap-3"
              >
                <input type="hidden" name="category_id" value={c.id} />
                <select name="metric" class="select select-bordered select-sm">
                  <option
                    :for={{value, label} <- metric_options()}
                    value={value}
                    selected={to_string(ReportesCm.Metrics.bucket(c) || :none) == value}
                  >
                    {label}
                  </option>
                </select>
                <label class="flex items-center gap-1 text-xs text-base-content/70">
                  <input type="hidden" name="supervision" value="false" />
                  <input
                    type="checkbox"
                    name="supervision"
                    value="true"
                    checked={c.supervision}
                    class="checkbox checkbox-xs"
                  /> Mide supervisión
                </label>
              </form>
            </li>
          </ul>
        </section>

        <section :if={@live_action == :config} id="roles" class="space-y-3">
          <h2 class="text-lg font-semibold">Roles → categorías</h2>
          <ul id="role-list" class="divide-y divide-base-300 rounded-lg border border-base-300">
            <li :if={@roles == []} class="p-3 text-sm text-base-content/60">Sin roles todavía.</li>
            <li :for={r <- @roles} id={"role-#{r.id}"} class="flex items-center justify-between p-3">
              <span class="text-sm">
                <strong>{r.label}</strong>
                → {r.category.name}
                <span :if={r.synonyms != []} class="text-base-content/60">
                  ({Enum.join(r.synonyms, ", ")})
                </span>
              </span>
              <button
                phx-click="delete_role"
                phx-value-id={r.id}
                data-confirm="¿Quitar este rol?"
                class="btn btn-ghost btn-xs"
              >
                <.icon name="hero-trash" class="size-4" />
              </button>
            </li>
          </ul>

          <.form
            for={%{}}
            as={:role}
            id="role-form"
            phx-submit="add_role"
            class="grid gap-2 sm:grid-cols-2"
          >
            <input name="role[label]" placeholder="Rol (ej. Líderes)" class="input input-bordered" />
            <select name="role[category_id]" class="select select-bordered">
              <option value="">Categoría de Church Metrics</option>
              <option :for={k <- @categories} value={k.id}>{k.name}</option>
            </select>
            <input
              name="role[synonyms]"
              placeholder="Sinónimos, separados por coma"
              class="input input-bordered sm:col-span-2"
            />
            <button type="submit" id="add-role" class="btn btn-primary sm:col-span-2">
              Agregar rol
            </button>
          </.form>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
