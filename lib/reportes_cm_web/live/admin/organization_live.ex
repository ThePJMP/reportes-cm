defmodule ReportesCmWeb.Admin.OrganizationLive do
  @moduledoc """
  Organización (solo admin): WAHA, Church Metrics y el grupo donde el bot publica los reportes.
  Las llaves y el secreto del webhook son write-only: nunca viajan al navegador;
  vacío = conservar el valor actual.
  """
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

  alias ReportesCm.ChurchMetrics.Sync
  alias ReportesCm.Setup.Organization
  alias ReportesCm.WhatsApp.Waha

  @plain ~w(name language timezone cm_email waha_url waha_session report_chat_id summary_day
    correction_window_days outlier_factor outlier_min_weeks publish_notes)
  @days ~w(Domingo Lunes Martes Miércoles Jueves Viernes Sábado)
  @secret ~w(cm_api_key waha_api_key waha_webhook_secret)
  # Vacío = no tocar (la sesión se elige después; el nombre tiene valor por defecto).
  @blank_nil ~w(name waha_session correction_window_days outlier_factor outlier_min_weeks)

  @impl true
  def mount(_params, _session, socket), do: {:ok, load(socket)}

  @impl true
  def handle_event("save", %{"org" => params}, socket) do
    params =
      params
      |> Map.take(@plain ++ @secret)
      |> Map.reject(fn {k, v} -> (k in @secret or k in @blank_nil) and v == "" end)

    result =
      case socket.assigns.org do
        nil -> Organization |> Ash.Changeset.for_create(:create, params) |> Ash.create()
        org -> org |> Ash.Changeset.for_update(:update, params) |> Ash.update()
      end

    case result do
      {:ok, _} ->
        {:noreply, socket |> load() |> put_flash(:info, "Organización guardada")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo guardar: revisa los campos")}
    end
  end

  def handle_event("validate", %{"org" => params}, socket) do
    {:noreply, assign(socket, :form, to_form(Map.take(params, @plain), as: :org))}
  end

  # Lista sesiones y grupos con la URL/llave ya guardadas; si WAHA rechaza una
  # lista (permisos de la clave), ese campo queda como texto.
  def handle_event("discover", _, %{assigns: %{org: nil}} = socket), do: {:noreply, socket}

  def handle_event("discover", _, socket) do
    org = socket.assigns.org
    creds = %{waha_url: org.waha_url, waha_api_key: org.waha_api_key}
    session = socket.assigns.form.params["waha_session"] || org.waha_session

    sessions = ok_or_empty(Waha.list_sessions(creds))
    groups = if session in [nil, ""], do: [], else: ok_or_empty(Waha.list_groups(creds, session))

    socket = assign(socket, sessions: sessions, groups: groups)

    if groups == [] and sessions == [],
      do:
        {:noreply,
         put_flash(socket, :error, "No se pudo leer WAHA: revisa URL, clave y permisos")},
      else: {:noreply, socket}
  end

  def handle_event("sync", _, %{assigns: %{org: nil}} = socket), do: {:noreply, socket}

  def handle_event("sync", _, socket) do
    case Sync.run(socket.assigns.org) do
      {:ok, %{campuses: c, categories: k, service_times: t}} ->
        msg = "Sincronizado: #{c} campus, #{k} categorías, #{t} horarios"
        {:noreply, put_flash(socket, :info, msg)}

      {:error, reason} ->
        # Sin detalle de la respuesta: podría traer datos de la cuenta.
        {:noreply, put_flash(socket, :error, "No se pudo sincronizar (#{error_kind(reason)})")}
    end
  end

  defp error_kind(:unauthorized), do: "credenciales de Church Metrics rechazadas"
  defp error_kind(:rate_limited), do: "límite de la API, intenta en un minuto"
  defp error_kind({:http, status, _}), do: "HTTP #{status}"

  defp error_kind(%{__exception__: true} = e) when is_struct(e, Req.TransportError),
    do: "error de red"

  defp error_kind(%{__exception__: true} = e),
    do: e |> Exception.message() |> String.slice(0, 200)

  defp error_kind(_), do: "error inesperado"

  defp days, do: @days

  defp load(socket) do
    org = Ash.read!(Organization) |> List.first()

    values =
      if org,
        do: Map.new(@plain, &{&1, Map.get(org, String.to_existing_atom(&1))}),
        else: %{"timezone" => "America/Mexico_City", "language" => "en"}

    socket
    |> assign(:org, org)
    |> assign(:configured, configured(org))
    |> assign(:webhook_url, ReportesCmWeb.Endpoint.url() <> "/webhooks/waha")
    |> assign(:form, to_form(values, as: :org))
    |> assign(sessions: [], groups: [])
  end

  defp ok_or_empty({:ok, list}), do: list
  defp ok_or_empty(_), do: []

  # Opciones de un select; conserva el valor actual aunque no venga en la lista.
  defp options(items, current) do
    items = Enum.map(items, fn %{id: id, name: name} -> {name, id} end)

    if current in [nil, ""] or Enum.any?(items, &(elem(&1, 1) == current)),
      do: items,
      else: [{current, current} | items]
  end

  defp configured(nil), do: %{}

  defp configured(org),
    do: Map.new(@secret, &{&1, not is_nil(Map.get(org, String.to_existing_atom(&1)))})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} active={:organization} counts={assigns[:nav_counts] || %{}}>
      <div class="">
        <.link
          id="open-wizard"
          navigate={~p"/admin/onboarding"}
          class="mb-6 flex items-center justify-between rounded-xl border border-primary/30 bg-primary/5 p-4 text-sm transition hover:bg-primary/10"
        >
          <span>
            <strong class="block">¿Primera vez? Usa el asistente paso a paso</strong>
            <span class="text-base-content/60">Esta página es para ajustes avanzados.</span>
          </span>
          <.icon name="hero-arrow-right" class="size-5" />
        </.link>
        <h1 class="text-2xl font-semibold mb-2">Organización</h1>
        <p class="mb-6 text-sm">
          URL del webhook para WAHA: <code id="webhook-url">{@webhook_url}</code>
        </p>

        <.form for={@form} id="org-form" phx-change="validate" phx-submit="save" class="space-y-4">
          <.input field={@form[:name]} label="Nombre" />
          <.input
            field={@form[:language]}
            type="select"
            label={gettext("Language")}
            options={[{"English", "en"}, {"Español", "es"}]}
          />
          <.input field={@form[:timezone]} label="Zona horaria (IANA)" />
          <.input field={@form[:waha_url]} label="URL de WAHA" />
          <.secret name="waha_api_key" label="API key de WAHA" set?={@configured["waha_api_key"]} />
          <button
            :if={@org}
            id="discover-waha"
            type="button"
            phx-click="discover"
            class="btn btn-sm"
          >
            Cargar sesiones y grupos desde WAHA
          </button>
          <%= if @sessions == [] do %>
            <.input field={@form[:waha_session]} label="Sesión de WAHA" />
          <% else %>
            <.input
              field={@form[:waha_session]}
              type="select"
              label="Sesión de WAHA"
              options={options(Enum.map(@sessions, &%{id: &1, name: &1}), @form[:waha_session].value)}
            />
          <% end %>
          <%= if @groups == [] do %>
            <.input field={@form[:report_chat_id]} label="Chat del grupo (…@g.us)" />
          <% else %>
            <.input
              field={@form[:report_chat_id]}
              type="select"
              label="Grupo donde el bot publica los reportes"
              prompt="Elige un grupo"
              options={options(@groups, @form[:report_chat_id].value)}
            />
          <% end %>
          <.input
            field={@form[:summary_day]}
            type="select"
            label="Día del resumen semanal en el grupo (8:00)"
            options={[{"Desactivado", ""} | Enum.with_index(days(), fn d, i -> {d, i} end)]}
          />
          <.input
            field={@form[:correction_window_days]}
            type="number"
            min="1"
            max="60"
            label="Días para corregir un reporte ya publicado"
          />
          <.input
            field={@form[:outlier_factor]}
            type="number"
            min="2"
            max="20"
            label="Pedir confirmación si una cifra supera N veces lo habitual del campus"
          />
          <.input
            field={@form[:outlier_min_weeks]}
            type="number"
            min="1"
            max="52"
            label="Semanas de historial mínimas para esa comprobación"
          />
          <.input
            field={@form[:publish_notes]}
            type="checkbox"
            label="Publicar en Church Metrics las notas de los reportes (sin teléfonos ni correos)"
          />
          <.input field={@form[:cm_email]} label="Correo de Church Metrics" />
          <.secret
            name="waha_webhook_secret"
            label="Secreto del webhook (HMAC)"
            set?={@configured["waha_webhook_secret"]}
          />
          <.secret
            name="cm_api_key"
            label="API key de Church Metrics"
            set?={@configured["cm_api_key"]}
          />
          <button id="save-org" type="submit" class="btn btn-primary">Guardar</button>
        </.form>

        <button
          :if={@org}
          id="sync-org"
          phx-click="sync"
          phx-disable-with="Sincronizando…"
          class="btn mt-6"
        >
          Sincronizar con Church Metrics
        </button>
      </div>
    </Layouts.app>
    """
  end

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :set?, :boolean, default: false

  defp secret(assigns) do
    ~H"""
    <div>
      <.input
        type="password"
        id={"org_#{@name}"}
        name={"org[#{@name}]"}
        value=""
        label={@label}
        autocomplete="off"
      />
      <p id={"#{@name}-status"} class="text-xs mt-1">
        {if @set?, do: "Configurada (vacío = conservar)", else: "Sin configurar"}
      </p>
    </div>
    """
  end
end
