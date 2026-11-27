defmodule ReportesCmWeb.Admin.OrganizationLive do
  @moduledoc """
  Organization (admin only): WAHA, Church Metrics and the group where the bot posts reports.
  Keys and the webhook secret are write-only: they never travel to the browser;
  blank = keep the current value.
  """
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_demo_readonly}

  alias ReportesCm.ChurchMetrics.Sync
  alias ReportesCm.Setup.Organization
  alias ReportesCm.WhatsApp.Waha

  @plain ~w(name language currency timezone cm_email waha_url waha_session report_chat_id summary_day
    correction_window_days outlier_factor outlier_min_weeks publish_notes)
  @days [
    gettext_noop("Sunday"),
    gettext_noop("Monday"),
    gettext_noop("Tuesday"),
    gettext_noop("Wednesday"),
    gettext_noop("Thursday"),
    gettext_noop("Friday"),
    gettext_noop("Saturday")
  ]
  @secret ~w(cm_api_key waha_api_key waha_webhook_secret)
  # Blank = leave untouched (the session is chosen later; the name has a default).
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
        {:noreply, socket |> load() |> put_flash(:info, gettext("Organization saved"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save: check the fields"))}
    end
  end

  def handle_event("validate", %{"org" => params}, socket) do
    {:noreply, assign(socket, :form, to_form(Map.take(params, @plain), as: :org))}
  end

  # Lists sessions and groups using the saved URL/key; if WAHA rejects a
  # list (key permissions), that field stays a plain text input.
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
         put_flash(socket, :error, gettext("Could not read WAHA: check URL, key and permissions"))},
      else: {:noreply, socket}
  end

  def handle_event("sync", _, %{assigns: %{org: nil}} = socket), do: {:noreply, socket}

  def handle_event("sync", _, socket) do
    case Sync.run(socket.assigns.org) do
      {:ok, %{campuses: c, categories: k, service_times: t}} ->
        msg =
          gettext(
            "Synced: %{campuses} campuses, %{categories} categories, %{times} service times",
            campuses: c,
            categories: k,
            times: t
          )

        {:noreply, put_flash(socket, :info, msg)}

      {:error, reason} ->
        # No response details: they could carry account data.
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Could not sync (%{reason})", reason: error_kind(reason))
         )}
    end
  end

  defp error_kind(:unauthorized), do: gettext("Church Metrics credentials rejected")
  defp error_kind(:rate_limited), do: gettext("API rate limit, try again in a minute")
  defp error_kind({:http, status, _}), do: "HTTP #{status}"

  defp error_kind(%{__exception__: true} = e) when is_struct(e, Req.TransportError),
    do: gettext("network error")

  defp error_kind(%{__exception__: true} = e),
    do: e |> Exception.message() |> String.slice(0, 200)

  defp error_kind(_), do: gettext("unexpected error")

  defp days, do: Enum.map(@days, &Gettext.gettext(ReportesCmWeb.Gettext, &1))

  defp load(socket) do
    demo? = ReportesCm.Demo.Mode.enabled?()
    # Demo: sanitized sample values, never the stored organization (credentials, URLs, group ids).
    org = if demo?, do: nil, else: Ash.read!(Organization) |> List.first()

    values =
      cond do
        demo? ->
          ReportesCm.Demo.Mode.sample_org()

        org ->
          Map.new(@plain, &{&1, Map.get(org, String.to_existing_atom(&1))})

        true ->
          %{"timezone" => "America/Mexico_City", "language" => "en", "currency" => "MXN"}
      end

    socket
    |> assign(:org, org)
    |> assign(:demo?, demo?)
    |> assign(:configured, if(demo?, do: Map.new(@secret, &{&1, true}), else: configured(org)))
    |> assign(
      :webhook_url,
      if(demo?,
        do: "https://demo.example.invalid/webhooks/waha",
        else: ReportesCmWeb.Endpoint.url() <> "/webhooks/waha"
      )
    )
    |> assign(:form, to_form(values, as: :org))
    |> assign(sessions: [], groups: [])
  end

  defp ok_or_empty({:ok, list}), do: list
  defp ok_or_empty(_), do: []

  # Select options; keeps the current value even if it isn't in the list.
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
    <Layouts.app
      flash={@flash}
      active={:organization}
      counts={assigns[:nav_counts] || %{}}
      title={gettext("Organization")}
    >
      <div class="space-y-6">
        <Layouts.read_only_notice
          :if={@demo?}
          text={
            gettext(
              "Sample values: credentials, the Church Metrics sync and the WhatsApp connection are not available in the demo."
            )
          }
        />
        <.link
          :if={!@demo?}
          id="open-wizard"
          navigate={~p"/admin/onboarding"}
          class="mb-6 flex items-center justify-between rounded-xl border border-primary/30 bg-primary/5 p-4 text-sm transition hover:bg-primary/10"
        >
          <span>
            <strong class="block">{gettext("First time? Use the step-by-step wizard")}</strong>
            <span class="text-base-content/70">{gettext("This page is for advanced settings.")}</span>
          </span>
          <.icon name="hero-arrow-right" class="size-5" />
        </.link>
        <.form for={@form} id="org-form" phx-change="validate" phx-submit="save" class="space-y-6">
          <fieldset disabled={@demo?} class="contents">
            <.section title={gettext("General")} icon="hero-building-office">
              <div class="grid grid-cols-1 gap-x-4 sm:grid-cols-2">
                <div class="sm:col-span-2">
                  <.input field={@form[:name]} label={gettext("Name")} />
                </div>
                <.input
                  field={@form[:language]}
                  type="select"
                  label={gettext("Language")}
                  options={[{"English", "en"}, {"Español", "es"}]}
                />
                <.input
                  field={@form[:currency]}
                  label={gettext("Currency (ISO code, e.g. MXN)")}
                  maxlength="3"
                />
                <div class="sm:col-span-2">
                  <.input field={@form[:timezone]} label={gettext("Time zone (IANA)")} />
                </div>
              </div>
            </.section>

            <.section title={gettext("Church Metrics")} icon="hero-chart-bar">
              <div class="grid grid-cols-1 gap-x-4 sm:grid-cols-2">
                <.input field={@form[:cm_email]} label={gettext("Church Metrics email")} />
                <.secret
                  name="cm_api_key"
                  label={gettext("Church Metrics API key")}
                  set?={@configured["cm_api_key"]}
                />
                <div class="sm:col-span-2">
                  <.input
                    field={@form[:publish_notes]}
                    type="checkbox"
                    label={
                      gettext("Publish report notes to Church Metrics (no phone numbers or emails)")
                    }
                  />
                </div>
              </div>
              <button
                :if={@org || @demo?}
                id="sync-org"
                type="button"
                phx-click="sync"
                phx-disable-with={gettext("Syncing…")}
                class="btn btn-sm"
              >
                <.icon name="hero-arrow-path" class="size-4" />
                {gettext("Sync with Church Metrics")}
              </button>
            </.section>

            <.section title={gettext("WhatsApp (WAHA)")} icon="hero-chat-bubble-left-right">
              <p class="text-sm text-base-content/70">
                {gettext("Webhook URL for WAHA:")}
                <code id="webhook-url" class="rounded bg-base-200 px-1.5 py-0.5">{@webhook_url}</code>
              </p>
              <div class="grid grid-cols-1 gap-x-4 sm:grid-cols-2">
                <.input field={@form[:waha_url]} label={gettext("WAHA URL")} />
                <.secret
                  name="waha_api_key"
                  label={gettext("WAHA API key")}
                  set?={@configured["waha_api_key"]}
                />
                <.secret
                  name="waha_webhook_secret"
                  label={gettext("Webhook secret (HMAC)")}
                  set?={@configured["waha_webhook_secret"]}
                />
                <%= if @sessions == [] do %>
                  <.input field={@form[:waha_session]} label={gettext("WAHA session")} />
                <% else %>
                  <.input
                    field={@form[:waha_session]}
                    type="select"
                    label={gettext("WAHA session")}
                    options={
                      options(Enum.map(@sessions, &%{id: &1, name: &1}), @form[:waha_session].value)
                    }
                  />
                <% end %>
                <div class="sm:col-span-2">
                  <%= if @groups == [] do %>
                    <.input field={@form[:report_chat_id]} label={gettext("Group chat (…@g.us)")} />
                  <% else %>
                    <.input
                      field={@form[:report_chat_id]}
                      type="select"
                      label={gettext("Group where the bot posts reports")}
                      prompt={gettext("Choose a group")}
                      options={options(@groups, @form[:report_chat_id].value)}
                    />
                  <% end %>
                </div>
              </div>
              <button
                :if={@org || @demo?}
                id="discover-waha"
                type="button"
                phx-click="discover"
                class="btn btn-sm"
              >
                <.icon name="hero-arrow-path" class="size-4" />
                {gettext("Load sessions and groups from WAHA")}
              </button>
            </.section>

            <.section title={gettext("Reports")} icon="hero-document-chart-bar">
              <div class="grid grid-cols-1 gap-x-4 sm:grid-cols-2">
                <div class="sm:col-span-2">
                  <.input
                    field={@form[:summary_day]}
                    type="select"
                    label={
                      gettext(
                        "Day of the weekly summary (8:00). To the WhatsApp group, or by email to the admins if there is none"
                      )
                    }
                    options={[
                      {gettext("Disabled"), ""} | Enum.with_index(days(), fn d, i -> {d, i} end)
                    ]}
                  />
                </div>
                <.input
                  field={@form[:correction_window_days]}
                  type="number"
                  min="1"
                  max="60"
                  label={gettext("Days to correct an already published report")}
                />
                <.input
                  field={@form[:outlier_min_weeks]}
                  type="number"
                  min="1"
                  max="52"
                  label={gettext("Minimum weeks of history for that check")}
                />
                <div class="sm:col-span-2">
                  <.input
                    field={@form[:outlier_factor]}
                    type="number"
                    min="2"
                    max="20"
                    label={
                      gettext("Ask for confirmation if a figure exceeds N times the campus's usual")
                    }
                  />
                </div>
              </div>
            </.section>

            <div class="sticky bottom-0 -mx-1 flex justify-end border-t border-base-300 bg-base-100/90 px-1 py-3 backdrop-blur">
              <button id="save-org" type="submit" class="btn btn-primary">{gettext("Save")}</button>
            </div>
          </fieldset>
        </.form>
      </div>
    </Layouts.app>
    """
  end

  attr :title, :string, required: true
  attr :icon, :string, required: true
  slot :inner_block, required: true

  defp section(assigns) do
    ~H"""
    <section class="rounded-xl border border-base-300 bg-base-100 p-5 shadow-sm">
      <h2 class="mb-4 flex items-center gap-2 text-base font-semibold">
        <.icon name={@icon} class="size-5 text-primary" /> {@title}
      </h2>
      <div class="space-y-3">{render_slot(@inner_block)}</div>
    </section>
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
        {if @set?, do: gettext("Configured (blank = keep)"), else: gettext("Not configured")}
      </p>
    </div>
    """
  end
end
