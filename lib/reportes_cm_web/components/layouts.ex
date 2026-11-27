defmodule ReportesCmWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use ReportesCmWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  attr :active, :atom, default: nil, doc: "menu section to highlight"
  attr :counts, :map, default: %{}, doc: "pending counts shown next to the menu"
  attr :admin, :boolean, default: true, doc: "false: assistant-only menu (pastors)"
  attr :menu, :boolean, default: true, doc: "false: focused page (wizard) without the side menu"
  attr :wide, :boolean, default: false, doc: "use the full desktop width (dashboard)"
  attr :title, :string, default: nil
  attr :subtitle, :string, default: nil

  slot :inner_block, required: true

  # Core product experience first; administration is a separate group (never shown in demo mode).
  @core_nav [
    dashboard: {gettext_noop("Overview"), "/admin", "hero-squares-2x2", nil},
    assistant: {gettext_noop("AI Assistant"), "/assistant", "hero-chat-bubble-left-right", nil},
    campuses: {"Campus", "/admin/campuses", "hero-map-pin", nil}
  ]

  @admin_nav [
    leaders: {gettext_noop("Leaders"), "/admin/leaders", "hero-user-group", :leaders},
    review: {gettext_noop("Review"), "/admin/review", "hero-inbox", :review},
    config: {gettext_noop("Configuration"), "/admin/config", "hero-cog-6-tooth", :names},
    users: {gettext_noop("Users"), "/admin/users", "hero-users", nil}
  ]

  # Entries that only make sense with WhatsApp (see `AdminSummary.counts/0`).
  @whatsapp_only ~w(leaders review)a

  # Pages grouped under the single "Configuration" menu entry, shown as tabs.
  @config_tabs [
    config: {gettext_noop("Names"), "/admin/config"},
    organization: {gettext_noop("Organization"), "/admin/organization"},
    settings: {gettext_noop("AI and limits"), "/admin/settings"}
  ]

  def app(assigns) do
    assigns =
      assign(assigns, :config_tabs, @config_tabs)
      |> assign(:in_config?, Keyword.has_key?(@config_tabs, assigns.active))

    whatsapp? = assigns.counts[:whatsapp] == true
    demo? = ReportesCm.Demo.Mode.enabled?()

    admin_nav =
      if assigns.admin and not demo?,
        do: Enum.reject(@admin_nav, fn {key, _} -> key in @whatsapp_only and not whatsapp? end),
        else: []

    # A pastor (non-admin) only gets the assistant; demo visitors get the whole core experience.
    core_nav =
      if assigns.admin or demo?,
        do: @core_nav,
        else: Keyword.take(@core_nav, [:assistant])

    assigns = assign(assigns, core_nav: core_nav, admin_nav: admin_nav, demo?: demo?)

    ~H"""
    <div class={["min-h-screen", @menu && "lg:grid lg:grid-cols-[15rem_minmax(0,1fr)]"]}>
      <aside
        :if={@menu}
        id="admin-nav"
        class="bg-[#0F2E2A] text-white/80 lg:sticky lg:top-0 lg:flex lg:h-screen lg:flex-col"
      >
        <div class="flex items-center justify-between gap-3 px-4 py-3 lg:py-5">
          <.link
            navigate={if(@admin or @demo?, do: ~p"/admin", else: ~p"/assistant")}
            class="flex items-center gap-2.5 font-semibold text-white"
          >
            <img src={~p"/images/logo.svg"} width="26" alt="" /> CM AIde
          </.link>
          <.link
            :if={!@demo?}
            href={~p"/sign-out"}
            id="nav-sign-out-mobile"
            class="rounded-lg p-2 text-white/60 transition hover:bg-white/10 hover:text-white lg:hidden"
            aria-label={gettext("Sign out")}
          >
            <.icon name="hero-arrow-right-start-on-rectangle" class="size-5" />
          </.link>
        </div>

        <nav
          class="flex gap-1 overflow-x-auto px-3 pb-3 lg:flex-1 lg:flex-col lg:overflow-visible lg:pb-0"
          aria-label={gettext("Administration")}
        >
          <.nav_link
            :for={{key, item} <- @core_nav}
            key={key}
            item={item}
            active={@active}
            in_config?={@in_config?}
            counts={@counts}
          />
          <p
            :if={@admin_nav != []}
            class="mt-4 hidden px-3 text-[11px] font-medium uppercase tracking-wider text-white/40 lg:block"
          >
            {gettext("Administration")}
          </p>
          <.nav_link
            :for={{key, item} <- @admin_nav}
            key={key}
            item={item}
            active={@active}
            in_config?={@in_config?}
            counts={@counts}
          />
        </nav>

        <p
          :if={@demo?}
          id="demo-badge"
          class="mx-3 mb-3 rounded-lg border border-[#E8A33D]/40 px-3 py-2 text-xs text-[#F2C27A]"
        >
          {gettext("Demo environment")} · {gettext("synthetic data, read-only")}
        </p>

        <div class="hidden items-center justify-between gap-2 border-t border-white/10 p-3 lg:flex">
          <.theme_toggle />
          <.link
            :if={!@demo?}
            href={~p"/sign-out"}
            id="nav-sign-out"
            class="rounded-lg p-2 text-white/60 transition hover:bg-white/10 hover:text-white"
            aria-label={gettext("Sign out")}
          >
            <.icon name="hero-arrow-right-start-on-rectangle" class="size-5" />
          </.link>
        </div>
      </aside>

      <main class={["min-w-0 px-4 py-6 sm:px-8 lg:py-10", @menu && "bg-base-200/50"]}>
        <div class={["mx-auto space-y-6", if(@wide, do: "max-w-7xl", else: "max-w-3xl")]}>
          <.link
            :if={!@menu}
            navigate={~p"/admin"}
            class="flex items-center gap-2.5 font-semibold"
          >
            <img src={~p"/images/logo.svg"} width="26" alt="" /> CM AIde
          </.link>
          <div
            :if={@in_config?}
            id="config-tabs"
            role="tablist"
            aria-label={gettext("Configuration")}
            class="tabs tabs-box w-full overflow-x-auto"
          >
            <.link
              :for={{key, {label, path}} <- @config_tabs}
              id={"config-tab-#{key}"}
              navigate={path}
              role="tab"
              aria-current={if(@active == key, do: "page")}
              class={["tab flex-1 whitespace-nowrap", @active == key && "tab-active font-medium"]}
            >
              {Gettext.gettext(ReportesCmWeb.Gettext, label)}
            </.link>
          </div>
          <header :if={@title}>
            <h1 class="text-2xl font-semibold tracking-tight">{@title}</h1>
            <p :if={@subtitle} class="mt-1 text-sm text-base-content/60">{@subtitle}</p>
          </header>
          {render_slot(@inner_block)}
        </div>
      </main>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  attr :key, :atom, required: true
  attr :item, :any, required: true
  attr :active, :atom, default: nil
  attr :in_config?, :boolean, default: false
  attr :counts, :map, default: %{}

  defp nav_link(assigns) do
    {label, path, icon, badge} = assigns.item
    current? = assigns.active == assigns.key or (assigns.key == :config and assigns.in_config?)

    assigns =
      assign(assigns, label: label, path: path, icon: icon, badge: badge, current?: current?)

    ~H"""
    <.link
      id={"nav-#{@key}"}
      navigate={@path}
      aria-current={if(@current?, do: "page")}
      class={[
        "group flex items-center gap-2.5 whitespace-nowrap rounded-lg px-3 py-2 text-sm transition-colors",
        "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#E8A33D]",
        if(@current?,
          do: "bg-white/12 font-medium text-white",
          else: "hover:bg-white/8 hover:text-white"
        )
      ]}
    >
      <.icon name={@icon} class="size-[18px] shrink-0" />
      <span class="flex-1">{Gettext.gettext(ReportesCmWeb.Gettext, @label)}</span>
      <span
        :if={@badge && Map.get(@counts, @badge, 0) > 0}
        id={"nav-#{@key}-count"}
        class="rounded-full bg-[#E8A33D] px-1.5 text-xs font-semibold text-[#2A1C00] tabular-nums"
      >
        {Map.get(@counts, @badge)}
      </span>
    </.link>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 [[data-theme-source=system]_&]:!left-0 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
