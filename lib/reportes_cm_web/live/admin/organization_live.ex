defmodule ReportesCmWeb.Admin.OrganizationLive do
  @moduledoc """
  Organización (solo admin): WAHA, Church Metrics y el grupo de reportes.
  Las llaves y el secreto del webhook son write-only: nunca viajan al navegador;
  vacío = conservar el valor actual.
  """
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

  alias ReportesCm.ChurchMetrics.Sync
  alias ReportesCm.Setup.Organization

  @plain ~w(name timezone cm_email waha_url waha_session report_chat_id)
  @secret ~w(cm_api_key waha_api_key waha_webhook_secret)

  @impl true
  def mount(_params, _session, socket), do: {:ok, load(socket)}

  @impl true
  def handle_event("save", %{"org" => params}, socket) do
    params =
      params
      |> Map.take(@plain ++ @secret)
      |> Map.reject(fn {k, v} -> k in @secret and v == "" end)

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
  defp error_kind(_), do: "error de red"

  defp load(socket) do
    org = Ash.read!(Organization) |> List.first()

    values =
      if org,
        do: Map.new(@plain, &{&1, Map.get(org, String.to_existing_atom(&1))}),
        else: %{"timezone" => "America/Mexico_City"}

    socket
    |> assign(:org, org)
    |> assign(:configured, configured(org))
    |> assign(:webhook_url, ReportesCmWeb.Endpoint.url() <> "/webhooks/waha")
    |> assign(:form, to_form(values, as: :org))
  end

  defp configured(nil), do: %{}

  defp configured(org),
    do: Map.new(@secret, &{&1, not is_nil(Map.get(org, String.to_existing_atom(&1)))})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-2xl py-10">
        <h1 class="text-2xl font-semibold mb-2">Organización</h1>
        <p class="mb-6 text-sm">
          URL del webhook para WAHA: <code id="webhook-url">{@webhook_url}</code>
        </p>

        <.form for={@form} id="org-form" phx-submit="save" class="space-y-4">
          <.input field={@form[:name]} label="Nombre" />
          <.input field={@form[:timezone]} label="Zona horaria (IANA)" />
          <.input field={@form[:waha_url]} label="URL de WAHA" />
          <.input field={@form[:waha_session]} label="Sesión de WAHA" />
          <.input field={@form[:report_chat_id]} label="Chat del grupo (…@g.us)" />
          <.input field={@form[:cm_email]} label="Correo de Church Metrics" />
          <.secret name="waha_api_key" label="API key de WAHA" set?={@configured["waha_api_key"]} />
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
