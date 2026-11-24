defmodule ReportesCmWeb.Admin.OnboardingLive do
  @moduledoc """
  Asistente de configuración (solo admin) en 5 pasos: Claude → WhatsApp (WAHA) →
  Church Metrics → Webhook → Listo. Cada paso se guarda al avanzar, así que se puede
  salir y volver: el paso inicial es el primero incompleto. Las llaves son write-only.
  """
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_setup_or_admin}

  alias ReportesCm.Accounts
  alias ReportesCm.AI.Anthropic
  alias ReportesCm.ChurchMetrics.Sync
  alias ReportesCm.Setup.{Campus, Organization, Settings}
  alias ReportesCm.WhatsApp.Waha

  @steps [
    {0, "Cuenta", "hero-user-circle"},
    {1, "Claude", "hero-sparkles"},
    {2, "WhatsApp", "hero-chat-bubble-left-right"},
    {3, "Church Metrics", "hero-chart-bar"},
    {4, "Webhook", "hero-bolt"},
    {5, "Listo", "hero-check-badge"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    socket =
      assign(socket,
        steps: @steps,
        new_secret: nil,
        webhook_ok: false,
        sync: nil,
        sessions: [],
        groups: [],
        waha_error: nil,
        webhook_url: webhook_url(ReportesCmWeb.Endpoint.url()),
        login: nil,
        account_error: nil
      )

    if socket.assigns.current_user do
      socket = load(socket)
      {:ok, assign(socket, :step, Enum.find(1..4, 5, &(not socket.assigns.done[&1])))}
    else
      # Sin sesión solo llegamos aquí si aún no hay admin: toca crear la cuenta.
      {:ok, assign(socket, step: 0, done: %{}, org: nil)}
    end
  end

  # ── Eventos ────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("create_admin", %{"account" => a}, %{assigns: %{current_user: nil}} = socket) do
    result =
      if a["password"] == a["password_confirmation"],
        do: Accounts.create_first_admin(String.trim(a["email"] || ""), a["password"]),
        else: {:error, :mismatch}

    case result do
      {:ok, _} ->
        # El formulario oculto inicia sesión por la ruta de AshAuthentication.
        {:noreply,
         assign(socket, login: %{email: String.trim(a["email"]), password: a["password"]})}

      {:error, :already_set_up} ->
        {:noreply, redirect(socket, to: ~p"/sign-in")}

      {:error, reason} ->
        {:noreply, assign(socket, :account_error, account_error(reason))}
    end
  end

  # Sin sesión no se acepta ningún otro evento.
  def handle_event(_, _, %{assigns: %{current_user: nil}} = socket), do: {:noreply, socket}

  def handle_event("go", %{"step" => step}, socket) do
    step = String.to_integer(step)
    socket = if step == 2, do: discover(socket), else: socket
    {:noreply, assign(socket, :step, step)}
  end

  def handle_event("save_ai", %{"ai" => params}, socket) do
    case Settings.save(
           Map.take(params, ["anthropic_api_key", "anthropic_model"]),
           socket.assigns.current_user
         ) do
      {:ok, _} -> {:noreply, socket |> load() |> assign(:step, 2) |> discover()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Revisa el modelo elegido")}
    end
  end

  # Conecta con solo URL + llave: crea la organización y lista sesiones desde WAHA.
  def handle_event("connect_waha", %{"waha" => params}, socket) do
    attrs = params |> Map.take(~w(waha_url waha_api_key)) |> present()

    case upsert(socket.assigns.org, attrs) do
      {:ok, _} -> {:noreply, socket |> load() |> discover()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Revisa la URL de WAHA")}
    end
  end

  def handle_event("pick_session", %{"waha" => %{"waha_session" => session}}, socket) do
    case upsert(socket.assigns.org, %{waha_session: blank_nil(session), report_chat_id: nil}) do
      {:ok, _} -> {:noreply, socket |> load() |> discover()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Esa sesión ya está en uso")}
    end
  end

  def handle_event("save_group", %{"waha" => %{"report_chat_id" => chat}}, socket) do
    {:ok, _} = upsert(socket.assigns.org, %{report_chat_id: blank_nil(chat)})
    {:noreply, socket |> load() |> assign(:step, 3)}
  end

  def handle_event("save_cm", %{"cm" => params}, socket) do
    attrs = params |> Map.take(~w(name timezone cm_email cm_api_key)) |> present()

    with {:ok, org} <- save_org(socket.assigns.org, attrs),
         {:ok, counts} <- sync(org) do
      {:noreply, socket |> load() |> assign(sync: counts, step: 4)}
    else
      {:error, message} ->
        {:noreply, socket |> load() |> put_flash(:error, message)}
    end
  end

  def handle_event("public_url", %{"public" => %{"base" => base}}, socket),
    do: {:noreply, assign(socket, :webhook_url, webhook_url(base))}

  # Registra el webhook en WAHA con la API ya conectada (reinicia la sesión).
  def handle_event("setup_webhook", _, %{assigns: %{org: org}} = socket) do
    secret = org.waha_webhook_secret || Base.encode16(:crypto.strong_rand_bytes(32), case: :lower)
    {:ok, org} = upsert(org, %{waha_webhook_secret: secret})

    case Waha.configure_webhook(org, socket.assigns.webhook_url, secret) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load()
         |> assign(webhook_ok: true)
         |> put_flash(:info, "Webhook configurado en WAHA")}

      {:error, reason} ->
        {:noreply,
         socket
         |> load()
         |> put_flash(:error, "No se pudo configurar en WAHA: #{waha_error(reason)}")}
    end
  end

  def handle_event("gen_secret", _, socket) do
    secret = Base.encode16(:crypto.strong_rand_bytes(32), case: :lower)
    {:ok, _} = upsert(socket.assigns.org, %{waha_webhook_secret: secret})
    {:noreply, socket |> load() |> assign(:new_secret, secret)}
  end

  # ── Datos ──────────────────────────────────────────────────────────────────

  defp save_org(org, attrs) do
    case upsert(org, attrs) do
      {:ok, org} ->
        {:ok, org}

      {:error, error} ->
        fields = error |> Ash.Error.to_ash_error() |> field_errors()
        {:error, "No se pudo guardar los datos (#{fields})"}
    end
  end

  # Sync usa funciones con `!`: un fallo de base de datos llega como excepción.
  defp sync(org) do
    case Sync.run(org) do
      {:ok, counts} -> {:ok, counts}
      {:error, reason} -> {:error, "No se pudo sincronizar: #{error_kind(reason)}"}
    end
  rescue
    e -> {:error, "No se pudo sincronizar: #{e |> Exception.message() |> String.slice(0, 200)}"}
  end

  defp field_errors(%{errors: errors}) do
    errors
    |> Enum.map(fn e ->
      "#{Map.get(e, :field, "?")}: #{Exception.message(e) |> String.slice(0, 80)}"
    end)
    |> Enum.join("; ")
  end

  defp field_errors(error), do: Exception.message(error) |> String.slice(0, 200)

  defp upsert(nil, attrs) do
    Organization
    |> Ash.Changeset.for_create(:create, Map.put_new(attrs, :timezone, "America/Mexico_City"))
    |> Ash.create()
  end

  defp upsert(org, attrs), do: org |> Ash.Changeset.for_update(:update, attrs) |> Ash.update()

  defp load(socket) do
    org = Ash.read!(Organization) |> List.first()
    row = Settings.current()
    ai? = not is_nil(row && row.anthropic_api_key)

    done = %{
      1 => ai?,
      2 => !!(org && org.waha_url && org.waha_api_key && org.waha_session && org.report_chat_id),
      3 => !!(org && org.cm_email && org.cm_api_key && Ash.read!(Campus) != []),
      4 => !!(org && org.waha_webhook_secret),
      5 => false
    }

    assign(socket,
      org: org,
      done: done,
      ai_set?: ai?,
      models: Anthropic.supported_models(),
      model: (row && row.anthropic_model) || Anthropic.model()
    )
  end

  # Lista sesiones (y grupos si ya hay sesión). Si WAHA rechaza, se avisa en el paso.
  defp discover(%{assigns: %{org: %{waha_url: url, waha_api_key: key} = org}} = socket)
       when is_binary(url) and is_binary(key) do
    creds = %{waha_url: url, waha_api_key: key}
    sessions = items(Waha.list_sessions(creds))
    groups = if org.waha_session, do: items(Waha.list_groups(creds, org.waha_session)), else: []

    error =
      if sessions == [] and groups == [],
        do: "WAHA no respondió: revisa la URL, la llave y que tenga permiso de lectura."

    assign(socket, sessions: sessions, groups: groups, waha_error: error)
  end

  defp discover(socket), do: socket

  defp items({:ok, l}), do: l
  defp items(_), do: []

  defp present(map), do: Map.reject(map, fn {_, v} -> v == "" end)
  defp blank_nil(""), do: nil
  defp blank_nil(v), do: v

  defp waha_error({:http, status, msg}) when is_binary(msg), do: "HTTP #{status} (#{msg})"
  defp waha_error({:http, status, _}), do: "HTTP #{status}"
  defp waha_error({:http, status}), do: "HTTP #{status}"
  defp waha_error(_), do: "no se pudo conectar"

  defp webhook_url(base), do: String.trim_trailing(String.trim(base), "/") <> "/webhooks/waha"

  defp account_error(:invalid_email), do: "Escribe un correo válido."
  defp account_error(:weak_password), do: "La contraseña necesita al menos 8 caracteres."
  defp account_error(:mismatch), do: "Las contraseñas no coinciden."
  defp account_error(_), do: "No se pudo crear la cuenta."

  defp error_kind(:unauthorized), do: "credenciales de Church Metrics rechazadas"
  defp error_kind(:rate_limited), do: "límite de la API, intenta en un minuto"
  defp error_kind({:http, status, _}), do: "HTTP #{status}"

  defp error_kind(%{__exception__: true} = e) when is_struct(e, Req.TransportError),
    do: "error de red"

  defp error_kind(%{__exception__: true} = e),
    do: e |> Exception.message() |> String.slice(0, 200)

  defp error_kind(_), do: "error inesperado"

  # Opciones de un select; conserva el valor actual aunque no venga en la lista.
  defp opts(items, current) do
    items = Enum.map(items, fn %{id: id, name: name} -> {name, id} end)

    if current in [nil, ""] or Enum.any?(items, &(elem(&1, 1) == current)),
      do: items,
      else: [{current, current} | items]
  end

  # ── Vista ──────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} counts={assigns[:nav_counts] || %{}}>
      <div id="onboarding" class="">
        <header class="mb-8">
          <h1 class="text-2xl font-semibold tracking-tight">Configura tu bot</h1>
          <p class="mt-1 text-sm text-base-content/60">
            Unos pasos, unos minutos. Puedes salir y volver: lo guardado se conserva.
          </p>
        </header>

        <ol id="stepper" class="mb-8 flex items-start">
          <li :for={{n, label, icon} <- @steps} class="flex flex-1 items-start last:flex-none">
            <button
              type="button"
              id={"step-#{n}"}
              phx-click="go"
              phx-value-step={n}
              aria-current={if @step == n, do: "step"}
              class="group flex flex-col items-center gap-1.5 focus:outline-none"
            >
              <span class={[
                "flex size-10 items-center justify-center rounded-full border-2 transition-all duration-200",
                cond do
                  @step == n ->
                    "scale-110 border-primary bg-primary text-primary-content shadow-md"

                  @done[n] ->
                    "border-success bg-success text-success-content"

                  true ->
                    "border-base-300 bg-base-100 text-base-content/50 group-hover:border-primary/60"
                end
              ]}>
                <.icon
                  name={if @done[n] == true and @step != n, do: "hero-check", else: icon}
                  class="size-5"
                />
              </span>
              <span class={[
                "hidden text-xs sm:block",
                if(@step == n, do: "font-semibold", else: "text-base-content/60")
              ]}>
                {label}
              </span>
            </button>
            <span
              :if={n < 5}
              class={[
                "mx-2 mt-5 h-0.5 flex-1 rounded transition-colors duration-300",
                if(@done[n], do: "bg-success", else: "bg-base-300")
              ]}
            />
          </li>
        </ol>

        <section
          id={"panel-#{@step}"}
          class="rounded-2xl border border-base-300 bg-base-100 p-6 shadow-sm sm:p-8"
        >
          {step(assigns)}
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp step(%{step: 0} = assigns) do
    ~H"""
    <.heading
      title="Crea tu cuenta de administrador"
      hint="Será la única persona que podrá configurar el bot. Elige una contraseña de al menos 8 caracteres."
    />
    <.form
      for={%{}}
      as={:account}
      id="account-form"
      phx-submit="create_admin"
      class="space-y-5"
    >
      <.input
        type="email"
        id="account_email"
        name="account[email]"
        value=""
        label="Correo"
        autocomplete="username"
        required
      />
      <.input
        type="password"
        id="account_password"
        name="account[password]"
        value=""
        label="Contraseña"
        autocomplete="new-password"
        required
      />
      <.input
        type="password"
        id="account_password_confirmation"
        name="account[password_confirmation]"
        value=""
        label="Repite la contraseña"
        autocomplete="new-password"
        required
      />
      <p
        :if={@account_error}
        id="account-error"
        class="rounded-lg bg-error/10 p-3 text-sm text-error"
      >
        {@account_error}
      </p>
      <.nav next="Crear cuenta y continuar" />
    </.form>
    <%!-- Tras crear la cuenta, este formulario inicia sesión y nos devuelve al asistente. --%>
    <form
      :if={@login}
      id="login-form"
      action={~p"/auth/user/password/sign_in"}
      method="post"
      phx-trigger-action={true}
      class="hidden"
    >
      <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
      <input type="hidden" name="user[email]" value={@login.email} />
      <input type="hidden" name="user[password]" value={@login.password} />
    </form>
    """
  end

  defp step(%{step: 1} = assigns) do
    ~H"""
    <.heading
      title="Conecta Claude"
      hint="Claude lee los reportes y saca los números. Crea una llave en console.anthropic.com."
    />
    <.form for={%{}} as={:ai} id="ai-form" phx-submit="save_ai" class="space-y-5">
      <.input
        type="password"
        id="ai_anthropic_api_key"
        name="ai[anthropic_api_key]"
        value=""
        label="Llave de API"
        placeholder={if @ai_set?, do: "Ya configurada — vacío para conservar", else: "sk-ant-…"}
        autocomplete="off"
      />
      <.input
        type="select"
        id="ai_anthropic_model"
        name="ai[anthropic_model]"
        value={@model}
        label="Modelo"
        options={@models}
      />
      <.nav next="Guardar y continuar" />
    </.form>
    """
  end

  defp step(%{step: 2} = assigns) do
    ~H"""
    <.heading
      title="Conecta WhatsApp"
      hint="Solo necesitamos la URL de tu WAHA y su API key; el resto lo eliges de una lista."
    />
    <.form for={%{}} as={:waha} id="waha-form" phx-submit="connect_waha" class="space-y-5">
      <.input
        type="text"
        id="waha_waha_url"
        name="waha[waha_url]"
        value={@org && @org.waha_url}
        label="URL de WAHA"
        placeholder="https://waha.tudominio.com"
      />
      <.input
        type="password"
        id="waha_waha_api_key"
        name="waha[waha_api_key]"
        value=""
        label="API key de WAHA"
        placeholder={if @org && @org.waha_api_key, do: "Ya configurada — vacío para conservar"}
        autocomplete="off"
      />
      <button id="connect-waha" type="submit" class="btn btn-soft btn-primary w-full">
        <.icon name="hero-link" class="size-4" />
        {if @org && @org.waha_url, do: "Reconectar y cargar listas", else: "Conectar"}
      </button>
    </.form>

    <p :if={@waha_error} id="waha-error" class="mt-4 rounded-lg bg-error/10 p-3 text-sm text-error">
      {@waha_error}
    </p>

    <div
      :if={@org && @org.waha_url && @org.waha_api_key}
      class="mt-6 space-y-5 border-t border-base-300 pt-6"
    >
      <.form for={%{}} as={:waha} id="session-form" phx-change="pick_session">
        <.input
          :if={@sessions != []}
          type="select"
          id="waha_waha_session"
          name="waha[waha_session]"
          value={@org.waha_session}
          label="Sesión de WhatsApp"
          prompt="Elige una sesión"
          options={opts(Enum.map(@sessions, &%{id: &1, name: &1}), @org.waha_session)}
        />
        <.input
          :if={@sessions == []}
          type="text"
          id="waha_waha_session"
          name="waha[waha_session]"
          value={@org.waha_session}
          label="Sesión de WhatsApp"
          phx-debounce="blur"
        />
      </.form>
      <.form
        :if={@org.waha_session}
        for={%{}}
        as={:waha}
        id="group-form"
        phx-submit="save_group"
        class="space-y-5"
      >
        <.input
          :if={@groups != []}
          type="select"
          id="waha_report_chat_id"
          name="waha[report_chat_id]"
          value={@org.report_chat_id}
          label="Grupo donde el bot publica los reportes"
          prompt="Elige un grupo"
          options={opts(@groups, @org.report_chat_id)}
        />
        <.input
          :if={@groups == []}
          type="text"
          id="waha_report_chat_id"
          name="waha[report_chat_id]"
          value={@org.report_chat_id}
          label="Chat del grupo (…@g.us)"
        />
        <p :if={@sessions != []} id="no-groups" class="-mt-2 text-xs text-warning">
          Este número no está en ningún grupo ahora mismo. Agrégalo en WhatsApp al grupo donde
          quieres que el bot publique y pulsa «Reconectar y cargar listas», o pega el id del chat a mano.
        </p>
        <.nav back={1} next="Guardar y continuar" />
      </.form>
    </div>
    <.nav :if={!(@org && @org.waha_session)} back={1} />
    """
  end

  defp step(%{step: 3} = assigns) do
    ~H"""
    <.heading
      title="Conecta Church Metrics"
      hint="Con tus credenciales traemos campus, categorías y horarios. Al guardar se sincroniza solo."
    />
    <.form for={%{}} as={:cm} id="cm-form" phx-submit="save_cm" class="space-y-5">
      <div class="grid gap-5 sm:grid-cols-2">
        <.input
          type="text"
          id="cm_name"
          name="cm[name]"
          value={@org && @org.name}
          label="Nombre de la iglesia"
        />
        <.input
          type="select"
          id="cm_timezone"
          name="cm[timezone]"
          value={(@org && @org.timezone) || "America/Mexico_City"}
          label="Zona horaria"
          options={ReportesCmWeb.TimeZones.options(@org && @org.timezone)}
        />
      </div>
      <.input
        type="email"
        id="cm_cm_email"
        name="cm[cm_email]"
        value={@org && @org.cm_email}
        label="Correo de Church Metrics"
      />
      <.input
        type="password"
        id="cm_cm_api_key"
        name="cm[cm_api_key]"
        value=""
        label="API key de Church Metrics"
        placeholder={if @org && @org.cm_api_key, do: "Ya configurada — vacío para conservar"}
        autocomplete="off"
      />
      <.nav back={2} next="Guardar y sincronizar" />
    </.form>
    """
  end

  defp step(%{step: 4} = assigns) do
    ~H"""
    <.heading
      title="Conecta el webhook"
      hint="WAHA enviará cada mensaje nuevo a la app, firmado. Lo configuramos por ti con la API."
    />
    <div class="space-y-5">
      <div :if={@sync} id="sync-result" class="rounded-lg bg-success/10 p-3 text-sm text-success">
        Sincronizado: {@sync.campuses} campus, {@sync.categories} categorías, {@sync.service_times} horarios.
      </div>
      <.form for={%{}} as={:public} id="public-form" phx-change="public_url">
        <.input
          type="text"
          id="public_base"
          name="public[base]"
          value={String.replace_suffix(@webhook_url, "/webhooks/waha", "")}
          label="URL pública de esta app"
          phx-debounce="400"
        />
      </.form>
      <p id="webhook-url" class="break-all text-xs text-base-content/60">
        Webhook: <code>{@webhook_url}</code>
      </p>
      <p
        :if={String.contains?(@webhook_url, "localhost")}
        id="localhost-warning"
        class="rounded-lg bg-warning/10 p-3 text-sm text-warning"
      >
        Es una dirección local: WAHA no puede alcanzarla. Usa un túnel (ngrok, cloudflared) o tu dominio y pégala arriba.
      </p>
      <p :if={@webhook_ok} id="webhook-ok" class="rounded-lg bg-success/10 p-3 text-sm text-success">
        Listo: WAHA enviará los mensajes a esa URL.
      </p>
      <button
        id="setup-webhook"
        type="button"
        phx-click="setup_webhook"
        phx-disable-with="Configurando…"
        data-confirm="WAHA reiniciará la sesión unos segundos al guardar el webhook. ¿Continuar?"
        disabled={!(@org && @org.waha_session)}
        class="btn btn-primary w-full"
      >
        <.icon name="hero-bolt" class="size-4" />
        {if @webhook_ok or (@org && @org.waha_webhook_secret),
          do: "Volver a configurar el webhook",
          else: "Configurar webhook en WAHA"}
      </button>
      <details class="text-sm text-base-content/60">
        <summary class="cursor-pointer">Prefiero hacerlo a mano</summary>
        <div class="mt-3 space-y-3">
          <button id="gen-secret" type="button" phx-click="gen_secret" class="btn btn-sm btn-soft">
            <.icon name="hero-key" class="size-4" /> Generar secreto HMAC
          </button>
          <div :if={@new_secret}>
            <code id="new-secret" class="block break-all rounded-lg bg-base-200 p-3">
              {@new_secret}
            </code>
            <p class="mt-1 text-xs">Cópialo ahora; no volverá a mostrarse.</p>
          </div>
          <p>
            En WAHA → sesión <strong>{(@org && @org.waha_session) || "—"}</strong>
            → Webhooks: la URL de arriba, evento <code>message</code>, HMAC <code>sha512</code>.
          </p>
        </div>
      </details>
      <.nav back={3} next="Continuar" click="go" value={5} />
    </div>
    """
  end

  defp step(%{step: 5} = assigns) do
    ~H"""
    <div class="py-4 text-center">
      <span class="mx-auto mb-4 flex size-16 items-center justify-center rounded-full bg-success/15 text-success">
        <.icon name="hero-check-badge" class="size-9" />
      </span>
      <h2 class="text-xl font-semibold">¡Todo listo!</h2>
      <p class="mt-1 text-sm text-base-content/60">
        Manda un reporte al grupo de WhatsApp para probar el bot.
      </p>
    </div>
    <ul id="summary" class="my-6 divide-y divide-base-300 rounded-xl border border-base-300">
      <li
        :for={{n, label, _} <- Enum.slice(@steps, 1, 4)}
        class="flex items-center justify-between px-4 py-3 text-sm"
      >
        <span>{label}</span>
        <button
          type="button"
          phx-click="go"
          phx-value-step={n}
          class={["flex items-center gap-1", if(@done[n], do: "text-success", else: "text-warning")]}
        >
          <.icon
            name={if @done[n], do: "hero-check-circle", else: "hero-exclamation-circle"}
            class="size-5"
          />
          {if @done[n], do: "Listo", else: "Pendiente — completar"}
        </button>
      </li>
    </ul>
    <.link navigate={~p"/admin/organization"} class="btn btn-soft w-full">
      Ajustes avanzados
    </.link>
    """
  end

  attr :title, :string, required: true
  attr :hint, :string, required: true

  defp heading(assigns) do
    ~H"""
    <h2 class="text-xl font-semibold tracking-tight">{@title}</h2>
    <p class="mb-6 mt-1 text-sm text-base-content/60">{@hint}</p>
    """
  end

  attr :back, :integer, default: nil
  attr :next, :string, default: nil
  attr :click, :string, default: nil
  attr :value, :integer, default: nil

  defp nav(assigns) do
    ~H"""
    <div class="mt-6 flex items-center justify-between">
      <button :if={@back} type="button" phx-click="go" phx-value-step={@back} class="btn btn-ghost">
        <.icon name="hero-arrow-left" class="size-4" /> Atrás
      </button>
      <span :if={!@back} />
      <button
        :if={@next && !@click}
        type="submit"
        class="btn btn-primary"
        phx-disable-with="Guardando…"
      >
        {@next} <.icon name="hero-arrow-right" class="size-4" />
      </button>
      <button
        :if={@next && @click}
        type="button"
        phx-click={@click}
        phx-value-step={@value}
        class="btn btn-primary"
      >
        {@next} <.icon name="hero-arrow-right" class="size-4" />
      </button>
    </div>
    """
  end
end
