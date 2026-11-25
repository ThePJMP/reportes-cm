defmodule ReportesCmWeb.Admin.OnboardingLive do
  @moduledoc """
  Setup wizard (admin only): Claude → Church Metrics → Categories →
  WhatsApp (WAHA, with its webhook) → Done. Each step is saved when advancing, so you can
  leave and come back: the initial step is the first incomplete one. Keys are write-only.
  """
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_setup_or_admin}

  alias ReportesCm.Accounts
  alias ReportesCm.AI.Anthropic
  alias ReportesCm.ChurchMetrics.Sync
  alias ReportesCm.Reports.Workers.SyncHistory
  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Campus, Category, Organization, Settings}
  alias ReportesCm.WhatsApp.Waha

  # WhatsApp (and its webhook, set up with it) never blocks the wizard.
  @optional [2]

  @steps [
    {0, gettext_noop("Account"), "hero-user-circle"},
    {1, "Claude", "hero-sparkles"},
    {3, "Church Metrics", "hero-chart-bar"},
    {4, gettext_noop("Categories"), "hero-adjustments-horizontal"},
    {2, "WhatsApp", "hero-chat-bubble-left-right"},
    {5, gettext_noop("Done"), "hero-check-badge"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    socket =
      assign(socket,
        steps: @steps,
        timezone: browser_timezone(socket),
        wa_open: false,
        optional: @optional,
        sync: nil,
        sessions: [],
        groups: [],
        waha_error: nil,
        webhook_url:
          webhook_url(
            Application.get_env(:reportes_cm, :public_url) || ReportesCmWeb.Endpoint.url()
          ),
        login: nil,
        account_error: nil,
        history: :idle,
        polling?: false
      )

    if socket.assigns.current_user do
      socket = socket |> load() |> watch_history()
      {:ok, assign(socket, :step, Enum.find([1, 3, 4], 5, &(not socket.assigns.done[&1])))}
    else
      # Without a session we only get here if there is no admin yet: time to create the account.
      {:ok, assign(socket, step: 0, done: %{}, org: nil)}
    end
  end

  # ── Events ────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("create_admin", %{"account" => a}, %{assigns: %{current_user: nil}} = socket) do
    result =
      if a["password"] == a["password_confirmation"],
        do: Accounts.create_first_admin(String.trim(a["email"] || ""), a["password"]),
        else: {:error, :mismatch}

    case result do
      {:ok, _} ->
        # The hidden form signs in through the AshAuthentication route.
        {:noreply,
         assign(socket, login: %{email: String.trim(a["email"]), password: a["password"]})}

      {:error, :already_set_up} ->
        {:noreply, redirect(socket, to: ~p"/sign-in")}

      {:error, reason} ->
        {:noreply, assign(socket, :account_error, account_error(reason))}
    end
  end

  # Without a session no other event is accepted.
  def handle_event(_, _, %{assigns: %{current_user: nil}} = socket), do: {:noreply, socket}

  def handle_event("go", %{"step" => step}, socket) do
    step = String.to_integer(step)
    socket = if step == 2, do: discover(socket), else: socket
    {:noreply, assign(socket, :step, step)}
  end

  def handle_event("open_waha", _, socket), do: {:noreply, assign(socket, :wa_open, true)}

  def handle_event("save_ai", %{"ai" => params}, socket) do
    case Settings.save(
           Map.take(params, ["anthropic_api_key", "anthropic_model"]),
           socket.assigns.current_user
         ) do
      {:ok, _} -> {:noreply, socket |> load() |> assign(:step, 3)}
      {:error, _} -> {:noreply, put_flash(socket, :error, gettext("Check the chosen model"))}
    end
  end

  # Connects with just URL + key: creates the organization and lists sessions from WAHA.
  def handle_event("connect_waha", %{"waha" => params}, socket) do
    attrs = params |> Map.take(~w(waha_url waha_api_key)) |> present() |> with_timezone(socket)

    case upsert(socket.assigns.org, attrs) do
      {:ok, _} -> {:noreply, socket |> load() |> discover()}
      {:error, _} -> {:noreply, put_flash(socket, :error, gettext("Check the WAHA URL"))}
    end
  end

  def handle_event("pick_session", %{"waha" => %{"waha_session" => session}}, socket) do
    case upsert(socket.assigns.org, %{waha_session: blank_nil(session), report_chat_id: nil}) do
      {:ok, _} ->
        {:noreply, socket |> load() |> discover()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("That session is already in use"))}
    end
  end

  def handle_event("save_group", %{"waha" => %{"report_chat_id" => chat}}, socket) do
    {:ok, org} = upsert(socket.assigns.org, %{report_chat_id: blank_nil(chat)})

    case register_webhook(org, socket.assigns.webhook_url) do
      :ok ->
        {:noreply, socket |> load() |> assign(:step, 5)}

      :local ->
        {:noreply,
         socket
         |> load()
         |> assign(:step, 5)
         |> put_flash(
           :info,
           gettext(
             "This is a local address, so the webhook was not set up. Do it later in Advanced settings."
           )
         )}

      {:error, reason} ->
        {:noreply,
         socket
         |> load()
         |> put_flash(
           :error,
           gettext("Could not configure WAHA: %{reason}", reason: waha_error(reason))
         )}
    end
  end

  # Whatever categories this account has: the admin says which ones make up a meeting's total.
  def handle_event("save_categories", params, socket) do
    metrics = params["metric"] || %{}

    for c <- socket.assigns.categories,
        metric = Enum.find([:none, :suma, :total], &(to_string(&1) == metrics[c.id])),
        metric != (c.metric || :none),
        do: Setup.classify_category!(c, %{metric: metric}, authorize?: false)

    socket = load(socket)

    if socket.assigns.done[4] do
      {:noreply, assign(socket, :step, 2)}
    else
      {:noreply, put_flash(socket, :error, gettext("Choose at least one category that counts."))}
    end
  end

  def handle_event("retry_history", _, socket) do
    Oban.insert!(SyncHistory.new(%{}))
    {:noreply, watch_history(socket)}
  end

  def handle_event("save_cm", %{"cm" => params}, socket) do
    attrs = params |> Map.take(~w(cm_email cm_api_key)) |> present() |> with_timezone(socket)

    with {:ok, org} <- save_org(socket.assigns.org, attrs),
         {:ok, counts} <- sync(org) do
      # The history is many requests: it runs in the background, not inside this step.
      Oban.insert!(SyncHistory.new(%{}))
      {:noreply, socket |> load() |> watch_history() |> assign(sync: counts, step: 4)}
    else
      {:error, message} ->
        {:noreply, socket |> load() |> put_flash(:error, message)}
    end
  end

  # WAHA calls back to this app (PHX_HOST); a local address is unreachable from WAHA, so it is skipped.
  defp register_webhook(org, url) do
    if String.contains?(url, "localhost") do
      :local
    else
      secret =
        org.waha_webhook_secret || Base.encode16(:crypto.strong_rand_bytes(32), case: :lower)

      {:ok, org} = upsert(org, %{waha_webhook_secret: secret})

      case Waha.configure_webhook(org, url, secret) do
        {:ok, _} -> :ok
        {:error, reason} -> {:error, reason}
      end
    end
  end

  # ── Data ──────────────────────────────────────────────────────────────────

  defp save_org(org, attrs) do
    case upsert(org, attrs) do
      {:ok, org} ->
        {:ok, org}

      {:error, error} ->
        fields = error |> Ash.Error.to_ash_error() |> field_errors()
        {:error, gettext("Could not save the data (%{fields})", fields: fields)}
    end
  end

  # Sync uses `!` functions: a database failure arrives as an exception.
  defp sync(org) do
    case Sync.run(org) do
      {:ok, counts} ->
        {:ok, counts}

      {:error, reason} ->
        {:error, gettext("Could not sync: %{reason}", reason: error_kind(reason))}
    end
  rescue
    e ->
      {:error,
       gettext("Could not sync: %{reason}",
         reason: e |> Exception.message() |> String.slice(0, 200)
       )}
  end

  defp field_errors(%{errors: errors}) do
    errors
    |> Enum.map(fn e ->
      "#{Map.get(e, :field, "?")}: #{Exception.message(e) |> String.slice(0, 80)}"
    end)
    |> Enum.join("; ")
  end

  defp field_errors(error), do: Exception.message(error) |> String.slice(0, 200)

  # The browser's zone (sent when the socket connects) seeds a new organization; an existing one keeps its own.
  defp with_timezone(attrs, %{assigns: %{org: nil, timezone: tz}}) when is_binary(tz),
    do: Map.put(attrs, "timezone", tz)

  defp with_timezone(attrs, _socket), do: attrs

  # Only valid IANA names are kept; `get_connect_params` works in mount only.
  defp browser_timezone(socket) do
    tz = (get_connect_params(socket) || %{})["timezone"]

    if is_binary(tz) and match?({:ok, _}, DateTime.shift_zone(~U[2020-01-01 00:00:00Z], tz)),
      do: tz
  end

  defp upsert(nil, attrs) do
    Organization
    |> Ash.Changeset.for_create(:create, Map.put_new(attrs, "timezone", "America/Mexico_City"))
    |> Ash.create()
  end

  defp upsert(org, attrs), do: org |> Ash.Changeset.for_update(:update, attrs) |> Ash.update()

  defp counts?(c), do: c.metric in [:suma, :total] and c.format != "currency"

  @impl true
  def handle_info(:poll_history, socket),
    do: {:noreply, socket |> assign(:polling?, false) |> watch_history()}

  # Refreshes the import status and, while it runs, checks again every few seconds.
  defp watch_history(socket) do
    history = SyncHistory.status()
    socket = assign(socket, :history, history)

    if history == :importing and connected?(socket) and not socket.assigns.polling? do
      Process.send_after(self(), :poll_history, 3_000)
      assign(socket, :polling?, true)
    else
      socket
    end
  end

  defp load(socket) do
    org = Ash.read!(Organization) |> List.first()
    row = Settings.current()
    ai? = not is_nil(row && row.anthropic_api_key)
    categories = Ash.read!(Category, authorize?: false) |> Enum.filter(& &1.active)

    done = %{
      1 => ai?,
      2 => !!(org && org.waha_url && org.waha_api_key && org.waha_session && org.report_chat_id),
      3 =>
        !!(org && org.cm_email && org.cm_api_key && Ash.read!(Campus, authorize?: false) != []),
      4 => Enum.any?(categories, &counts?/1),
      5 => false
    }

    assign(socket,
      org: org,
      done: done,
      categories:
        categories |> Enum.reject(&(&1.format == "currency")) |> Enum.sort_by(& &1.name),
      ai_set?: ai?,
      models: Anthropic.supported_models(),
      model: (row && row.anthropic_model) || Anthropic.model()
    )
  end

  # Lists sessions (and groups if there is a session). If WAHA rejects, the step shows a warning.
  defp discover(%{assigns: %{org: %{waha_url: url, waha_api_key: key} = org}} = socket)
       when is_binary(url) and is_binary(key) do
    creds = %{waha_url: url, waha_api_key: key}
    sessions = items(Waha.list_sessions(creds))
    groups = if org.waha_session, do: items(Waha.list_groups(creds, org.waha_session)), else: []

    error =
      if sessions == [] and groups == [],
        do:
          gettext("WAHA did not respond: check the URL, the key and that it has read permission.")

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
  defp waha_error(_), do: gettext("could not connect")

  defp webhook_url(base), do: String.trim_trailing(String.trim(base), "/") <> "/webhooks/waha"

  defp account_error(:invalid_email), do: gettext("Enter a valid email.")
  defp account_error(:weak_password), do: gettext("The password needs at least 8 characters.")
  defp account_error(:mismatch), do: gettext("The passwords don't match.")
  defp account_error(_), do: gettext("Could not create the account.")

  defp error_kind(:unauthorized), do: gettext("Church Metrics credentials rejected")
  defp error_kind(:rate_limited), do: gettext("API rate limit, try again in a minute")
  defp error_kind({:http, status, _}), do: "HTTP #{status}"

  defp error_kind(%{__exception__: true} = e) when is_struct(e, Req.TransportError),
    do: gettext("network error")

  defp error_kind(%{__exception__: true} = e),
    do: e |> Exception.message() |> String.slice(0, 200)

  defp error_kind(_), do: gettext("unexpected error")

  # Select options; keeps the current value even if it isn't in the list.
  defp opts(items, current) do
    items = Enum.map(items, fn %{id: id, name: name} -> {name, id} end)

    if current in [nil, ""] or Enum.any?(items, &(elem(&1, 1) == current)),
      do: items,
      else: [{current, current} | items]
  end

  # ── View ──────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} menu={false}>
      <div id="onboarding" class="">
        <header class="mb-8">
          <h1 class="text-2xl font-semibold tracking-tight">{gettext("Set up your assistant")}</h1>
          <p class="mt-1 text-sm text-base-content/60">
            {gettext(
              "A few steps, a few minutes. You can leave and come back: what you saved is kept."
            )}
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
                  @step == n and n in @optional ->
                    "scale-110 border-primary bg-base-100 text-primary shadow-md"

                  @step == n ->
                    "scale-110 border-primary bg-primary text-primary-content shadow-md"

                  @done[n] ->
                    "border-success bg-success text-success-content"

                  n in @optional ->
                    "border-dashed border-base-300 bg-base-100 text-base-content/50 group-hover:border-primary/60"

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
                {Gettext.gettext(ReportesCmWeb.Gettext, label)}
                <span :if={n in @optional} class="block text-[11px] font-normal text-base-content/50">
                  {gettext("Optional")}
                </span>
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
      title={gettext("Create your administrator account")}
      hint={
        gettext(
          "This will be the only person who can configure the bot. Choose a password of at least 8 characters."
        )
      }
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
        label={gettext("Email")}
        autocomplete="username"
        required
      />
      <.input
        type="password"
        id="account_password"
        name="account[password]"
        value=""
        label={gettext("Password")}
        autocomplete="new-password"
        required
      />
      <.input
        type="password"
        id="account_password_confirmation"
        name="account[password_confirmation]"
        value=""
        label={gettext("Repeat the password")}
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
      <.nav next={gettext("Create account and continue")} />
    </.form>
    <%!-- After creating the account, this form signs in and brings us back to the wizard. --%>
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
      title={gettext("Connect Claude")}
      hint={
        gettext(
          "Claude reads the reports and extracts the numbers. Create a key at console.anthropic.com."
        )
      }
    />
    <.form for={%{}} as={:ai} id="ai-form" phx-submit="save_ai" class="space-y-5">
      <.input
        type="password"
        id="ai_anthropic_api_key"
        name="ai[anthropic_api_key]"
        value=""
        label={gettext("API key")}
        placeholder={
          if @ai_set?, do: gettext("Already configured — leave blank to keep"), else: "sk-ant-…"
        }
        autocomplete="off"
      />
      <.input
        type="select"
        id="ai_anthropic_model"
        name="ai[anthropic_model]"
        value={@model}
        label={gettext("Model")}
        options={@models}
      />
      <.nav next={gettext("Save and continue")} />
    </.form>
    """
  end

  defp step(%{step: 2} = assigns) do
    ~H"""
    <div :if={!@wa_open and !(@org && @org.waha_url)} id="whatsapp-choice">
      <h2 class="mb-5 text-xl font-semibold tracking-tight">
        {gettext("Do you want leaders to report by WhatsApp?")}
      </h2>
      <div class="grid gap-3 sm:grid-cols-2">
        <button
          id="skip-optional"
          type="button"
          phx-click="go"
          phx-value-step="5"
          class="group flex flex-col items-start gap-3 rounded-xl border border-base-300 p-5 text-left transition hover:border-primary hover:bg-primary/5 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
        >
          <span class="flex size-10 items-center justify-center rounded-lg bg-base-200 text-base-content/70 transition group-hover:bg-primary/10 group-hover:text-primary">
            <.icon name="hero-sparkles" class="size-5" />
          </span>
          <span>
            <span class="block font-semibold">{gettext("Not now")}</span>
            <span class="block text-sm text-base-content/60">
              {gettext("Use the assistant with Church Metrics data.")}
            </span>
          </span>
        </button>
        <button
          id="open-waha"
          type="button"
          phx-click="open_waha"
          class="group flex flex-col items-start gap-3 rounded-xl border border-base-300 p-5 text-left transition hover:border-primary hover:bg-primary/5 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
        >
          <span class="flex size-10 items-center justify-center rounded-lg bg-base-200 text-base-content/70 transition group-hover:bg-primary/10 group-hover:text-primary">
            <.icon name="hero-chat-bubble-left-right" class="size-5" />
          </span>
          <span>
            <span class="block font-semibold">{gettext("Connect WhatsApp")}</span>
            <span class="block text-sm text-base-content/60">
              {gettext("Leaders send their reports by chat.")}
            </span>
          </span>
        </button>
      </div>
      <.nav back={4} />
    </div>
    <div :if={@wa_open or (@org && @org.waha_url)} id="whatsapp-setup">
      <.heading
        title={gettext("Connect WhatsApp")}
        hint={gettext("We only need your WAHA URL and its API key; you pick the rest from a list.")}
      />
      <.form for={%{}} as={:waha} id="waha-form" phx-submit="connect_waha" class="space-y-5">
        <.input
          type="text"
          id="waha_waha_url"
          name="waha[waha_url]"
          value={@org && @org.waha_url}
          label={gettext("WAHA URL")}
          placeholder="https://waha.tudominio.com"
        />
        <.input
          type="password"
          id="waha_waha_api_key"
          name="waha[waha_api_key]"
          value=""
          label={gettext("WAHA API key")}
          placeholder={
            if @org && @org.waha_api_key, do: gettext("Already configured — leave blank to keep")
          }
          autocomplete="off"
        />
        <button id="connect-waha" type="submit" class="btn btn-soft btn-primary w-full">
          <.icon name="hero-link" class="size-4" />
          {if @org && @org.waha_url, do: gettext("Reconnect and load lists"), else: gettext("Connect")}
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
            label={gettext("WhatsApp session")}
            prompt={gettext("Choose a session")}
            options={opts(Enum.map(@sessions, &%{id: &1, name: &1}), @org.waha_session)}
          />
          <.input
            :if={@sessions == []}
            type="text"
            id="waha_waha_session"
            name="waha[waha_session]"
            value={@org.waha_session}
            label={gettext("WhatsApp session")}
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
            label={gettext("Group where the bot posts reports")}
            prompt={gettext("Choose a group")}
            options={opts(@groups, @org.report_chat_id)}
          />
          <.input
            :if={@groups == []}
            type="text"
            id="waha_report_chat_id"
            name="waha[report_chat_id]"
            value={@org.report_chat_id}
            label={gettext("Group chat (…@g.us)")}
          />
          <p :if={@sessions != []} id="no-groups" class="-mt-2 text-xs text-base-content/60">
            {gettext(
              "This number is not in any group right now. Add it in WhatsApp to the group where you want the bot to post and press «Reconnect and load lists», or paste the chat id by hand."
            )}
          </p>
          <.nav back={4} next={gettext("Save and continue")} />
        </.form>
      </div>
      <.nav :if={!(@org && @org.waha_session)} back={4} />
    </div>
    """
  end

  defp step(%{step: 3} = assigns) do
    ~H"""
    <.heading
      title={gettext("Connect Church Metrics")}
      hint={
        gettext(
          "With your credentials we bring in campuses, categories and schedules. Saving syncs automatically."
        )
      }
    />
    <.form for={%{}} as={:cm} id="cm-form" phx-submit="save_cm" class="space-y-5">
      <.input
        type="email"
        id="cm_cm_email"
        name="cm[cm_email]"
        value={@org && @org.cm_email}
        label={gettext("Church Metrics email")}
      />
      <.input
        type="password"
        id="cm_cm_api_key"
        name="cm[cm_api_key]"
        value=""
        label={gettext("Church Metrics API key")}
        placeholder={
          if @org && @org.cm_api_key, do: gettext("Already configured — leave blank to keep")
        }
        autocomplete="off"
      />
      <.nav back={1} next={gettext("Save and sync")} />
    </.form>
    """
  end

  defp step(%{step: 4} = assigns) do
    ~H"""
    <.heading
      title={gettext("Which categories make up the total?")}
      hint={gettext("Choose how each one adds up in a meeting's total. You can change this later.")}
    />
    <.form for={%{}} as={:categories} id="categories-form" phx-submit="save_categories">
      <ul class="divide-y divide-base-300 rounded-xl border border-base-300">
        <li
          :for={c <- @categories}
          id={"category-#{c.id}"}
          class="flex items-center justify-between gap-3 px-4 py-3 text-sm"
        >
          <span class="truncate">{c.name}</span>
          <select name={"metric[#{c.id}]"} class="select select-bordered select-sm">
            <option
              :for={{value, label} <- metric_options()}
              value={value}
              selected={value == to_string(c.metric || :none)}
            >
              {label}
            </option>
          </select>
        </li>
      </ul>
      <.nav back={3} next={gettext("Save and continue")} />
    </.form>
    """
  end

  defp step(%{step: 5} = assigns) do
    ~H"""
    <div class="py-4 text-center">
      <span class="mx-auto mb-4 flex size-16 items-center justify-center rounded-full bg-success/15 text-success">
        <.icon name="hero-check-badge" class="size-9" />
      </span>
      <h2 class="text-xl font-semibold">{gettext("All set!")}</h2>
      <p class="mt-1 text-sm text-base-content/60">
        <%= if Organization.whatsapp?(@org) do %>
          {gettext("Send a report to the WhatsApp group to test the bot.")}
        <% else %>
          {gettext("Ask the assistant about your campuses' numbers.")}
        <% end %>
      </p>
    </div>
    <p
      :if={@history == :importing}
      id="history-note"
      class="mt-2 text-center text-xs text-base-content/50"
    >
      {gettext(
        "Past reports are importing in the background; the assistant may need a few minutes to see them."
      )}
    </p>
    <div
      :if={match?({:failed, _}, @history)}
      id="history-failed"
      class="mt-2 rounded-lg border border-warning/40 bg-warning/10 p-3 text-center text-xs"
    >
      <p>{gettext("Could not import past reports. It will retry tonight.")}</p>
      <p class="mt-1 text-base-content/60">{elem(@history, 1)}</p>
      <button type="button" id="retry-history" phx-click="retry_history" class="btn btn-xs mt-2">
        {gettext("Retry")}
      </button>
    </div>
    <.link
      id="open-assistant"
      navigate={~p"/assistant"}
      class="btn btn-primary mt-6 w-full"
    >
      {gettext("Open the assistant")}
    </.link>
    <%!-- Only what is still missing: finished steps are already shown in the stepper. --%>
    <ul
      :if={Enum.any?(Enum.slice(@steps, 1, 4), fn {n, _, _} -> not @done[n] end)}
      id="summary"
      class="mt-4 divide-y divide-base-300 rounded-xl border border-base-300"
    >
      <li
        :for={{n, label, _} <- Enum.slice(@steps, 1, 4)}
        :if={not @done[n]}
        class="flex items-center justify-between px-4 py-3 text-sm"
      >
        <span>{Gettext.gettext(ReportesCmWeb.Gettext, label)}</span>
        <button
          type="button"
          phx-click="go"
          phx-value-step={n}
          class={[
            "flex items-center gap-1",
            cond do
              @done[n] -> "text-success"
              n in @optional -> "text-base-content/50"
              true -> "text-warning"
            end
          ]}
        >
          <.icon
            name={
              cond do
                @done[n] -> "hero-check-circle"
                n in @optional -> "hero-minus-circle"
                true -> "hero-exclamation-circle"
              end
            }
            class="size-5"
          />
          {cond do
            @done[n] -> gettext("Done")
            n in @optional -> gettext("Optional — connect")
            true -> gettext("Pending — complete")
          end}
        </button>
      </li>
    </ul>
    <.link navigate={~p"/admin/organization"} class="btn btn-ghost mt-2 w-full">
      {gettext("Advanced settings")}
    </.link>
    """
  end

  defp metric_options do
    [
      {"none", gettext("Doesn't count")},
      {"suma", gettext("Adds to attendance")},
      {"total", gettext("Is the total attendance")}
    ]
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
        <.icon name="hero-arrow-left" class="size-4" /> {gettext("Back")}
      </button>
      <span :if={!@back} />
      <button
        :if={@next && !@click}
        type="submit"
        class="btn btn-primary"
        phx-disable-with={gettext("Saving…")}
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
