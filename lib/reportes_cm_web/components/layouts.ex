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

  attr :text, :string, required: true

  @doc "Read-only demo notice; the controls below it are disabled."
  def read_only_notice(assigns) do
    ~H"""
    <p
      id="read-only-notice"
      class="flex items-start gap-2 rounded-lg border border-[#ecd9a8] bg-[#faf0d9] p-3 text-sm text-[#6b4608]"
    >
      <.icon name="hero-lock-closed" class="mt-0.5 size-4 shrink-0" />
      <span>
        <b class="font-semibold">{gettext("Read-only demo")}.</b>
        {@text}
      </span>
    </p>
    """
  end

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

  # Core product experience first; administration is a separate group (read-only in demo mode).
  @core_nav [
    dashboard: {gettext_noop("Overview"), "/admin", "hero-squares-2x2", nil},
    assistant: {gettext_noop("AI Assistant"), "/assistant", "hero-chat-bubble-left-right", nil},
    campuses: {gettext_noop("Campuses"), "/admin/campuses", "hero-map-pin", nil}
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
    config: {gettext_noop("Names & aliases"), "/admin/config"},
    organization: {gettext_noop("Organization"), "/admin/organization"},
    settings: {gettext_noop("AI and limits"), "/admin/settings"}
  ]

  def app(assigns) do
    assigns =
      assign(assigns, :config_tabs, @config_tabs)
      |> assign(:in_config?, Keyword.has_key?(@config_tabs, assigns.active))

    demo? = ReportesCm.Demo.Mode.enabled?()

    # Demo: the WhatsApp-only entries (real leaders' phones) never show; WAHA settings are read-only.
    whatsapp? = assigns.counts[:whatsapp] == true and not demo?

    admin_nav =
      if assigns.admin or demo?,
        do: Enum.reject(@admin_nav, fn {key, _} -> key in @whatsapp_only and not whatsapp? end),
        else: []

    # A pastor (non-admin) only gets the assistant; demo visitors get the whole core experience.
    core_nav =
      if assigns.admin or demo?,
        do: @core_nav,
        else: Keyword.take(@core_nav, [:assistant])

    assigns = assign(assigns, core_nav: core_nav, admin_nav: admin_nav, demo?: demo?)

    ~H"""
    <div class={["min-h-screen", @menu && "lg:grid lg:grid-cols-[13rem_minmax(0,1fr)]"]}>
      <aside
        :if={@menu}
        id="admin-nav"
        class="hidden border-r border-base-300 bg-base-100 lg:sticky lg:top-0 lg:flex lg:h-screen lg:flex-col lg:px-3.5 lg:py-5"
      >
        <.link
          navigate={if(@admin or @demo?, do: ~p"/admin", else: ~p"/assistant")}
          class="px-2.5 pb-5 font-serif text-xl tracking-tight"
        >
          CM <b class="font-medium text-primary">AIde</b>
        </.link>

        <nav class="flex flex-1 flex-col gap-1" aria-label={gettext("Administration")}>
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
            class="mt-4 px-2.5 text-[11px] font-medium uppercase tracking-wider text-base-content/70"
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

        <div class="flex items-center justify-between gap-2 border-t border-base-300 pt-3">
          <.theme_toggle />
          <.link
            :if={!@demo?}
            href={~p"/sign-out"}
            id="nav-sign-out"
            class="rounded-lg p-2 text-base-content/70 transition hover:bg-base-200 hover:text-base-content"
            aria-label={gettext("Sign out")}
          >
            <.icon name="hero-arrow-right-start-on-rectangle" class="size-5" />
          </.link>
        </div>
      </aside>

      <%!-- Mobile: brand bar + bottom tab bar (the assistant is the filled centre action) --%>
      <header
        :if={@menu}
        class="flex items-center justify-between border-b border-base-300 bg-base-100 px-4 py-3 lg:hidden"
      >
        <span class="font-serif text-xl tracking-tight">
          CM <b class="font-medium text-primary">AIde</b>
        </span>
        <.link
          :if={!@demo?}
          href={~p"/sign-out"}
          id="nav-sign-out-mobile"
          class="rounded-lg p-2 text-base-content/70"
          aria-label={gettext("Sign out")}
        >
          <.icon name="hero-arrow-right-start-on-rectangle" class="size-5" />
        </.link>
      </header>
      <%!-- "More" (administrators and demo visitors): the administrative destinations --%>
      <div
        :if={@menu and @admin_nav != []}
        id="more-sheet"
        class="fixed inset-x-0 bottom-16 z-30 hidden border-t border-base-300 bg-base-100 p-2 shadow-lg lg:hidden"
        phx-click-away={JS.hide(to: "#more-sheet")}
      >
        <.link
          :for={{key, {label, path, icon, _}} <- @admin_nav}
          id={"more-#{key}"}
          navigate={path}
          aria-current={if(@active == key or (key == :config and @in_config?), do: "page")}
          class={[
            "flex min-h-12 items-center gap-3 rounded-lg px-3 text-sm",
            if(@active == key or (key == :config and @in_config?),
              do: "bg-primary/10 font-semibold text-primary",
              else: "text-base-content/80"
            )
          ]}
        >
          <.icon name={icon} class="size-5" /> {Gettext.gettext(ReportesCmWeb.Gettext, label)}
        </.link>
      </div>
      <nav
        :if={@menu}
        id="tab-bar"
        class="fixed inset-x-0 bottom-0 z-40 flex h-16 items-stretch border-t border-base-300 bg-base-100 lg:hidden"
        aria-label={gettext("Primary")}
      >
        <.tab
          :for={{key, {label, path, icon, _badge}} <- @core_nav}
          id={"tab-#{key}"}
          navigate={path}
          icon={icon}
          label={Gettext.gettext(ReportesCmWeb.Gettext, label)}
          current?={@active == key}
        />
        <button
          :if={@admin_nav != []}
          id="tab-more"
          type="button"
          phx-click={JS.toggle(to: "#more-sheet")}
          aria-current={if(@active in Keyword.keys(@admin_nav) or @in_config?, do: "page")}
          class={tab_class(@active in Keyword.keys(@admin_nav) or @in_config?)}
        >
          <.icon name="hero-ellipsis-horizontal-circle" class="size-6" />
          <span>{gettext("More")}</span>
        </button>
      </nav>

      <%!-- The badge lives in the content column so the page stays exactly one screen tall --%>
      <div class="flex min-w-0 flex-col">
        <p
          :if={@demo?}
          id="demo-badge"
          class="border-b border-[#ecd9a8] bg-[#faf0d9] px-4 py-1.5 text-xs text-[#6b4608]"
        >
          <b class="font-semibold">{gettext("Demo environment · Synthetic data · Read-only")}</b>
        </p>
        <main class={[
          "min-w-0 flex-1 px-4 py-6 pb-24 sm:px-8 lg:py-8 lg:pb-8",
          @menu && "bg-base-200"
        ]}>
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
              class="flex w-full gap-1 overflow-x-auto rounded-xl border border-base-300 bg-base-100 p-1"
            >
              <.link
                :for={{key, {label, path}} <- @config_tabs}
                id={"config-tab-#{key}"}
                navigate={path}
                role="tab"
                aria-current={if(@active == key, do: "page")}
                class={[
                  "min-h-10 flex-1 whitespace-nowrap rounded-lg px-4 py-2 text-center text-sm transition-colors",
                  "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary",
                  if(@active == key,
                    do: "bg-primary/10 font-semibold text-primary",
                    else: "text-base-content/80 hover:bg-base-200"
                  )
                ]}
              >
                {Gettext.gettext(ReportesCmWeb.Gettext, label)}
              </.link>
            </div>
            <header :if={@title}>
              <h1 class="font-serif text-3xl font-medium tracking-tight">{@title}</h1>
              <p :if={@subtitle} class="mt-1 text-sm text-base-content/70">{@subtitle}</p>
            </header>
            {render_slot(@inner_block)}
          </div>
        </main>
      </div>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  attr :id, :string, required: true
  attr :navigate, :string, required: true
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :current?, :boolean, required: true

  # Every tab shares one active treatment: tinted icon pill, primary colour, top indicator.
  defp tab(assigns) do
    ~H"""
    <.link
      id={@id}
      navigate={@navigate}
      aria-current={if(@current?, do: "page")}
      class={tab_class(@current?)}
    >
      <.icon name={@icon} class="size-6" />
      <span>{@label}</span>
    </.link>
    """
  end

  defp tab_class(current?) do
    [
      "relative flex min-h-14 min-w-0 flex-1 flex-col items-center justify-center gap-0.5 px-1 text-[11px] transition-colors",
      "focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-primary",
      if(current?,
        do:
          "font-semibold text-primary before:absolute before:top-0 before:h-0.5 before:w-10 before:rounded-b before:bg-primary",
        else: "text-base-content/75 hover:text-base-content"
      )
    ]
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
        "flex items-center gap-2.5 whitespace-nowrap rounded-lg px-2.5 py-2 text-sm transition-colors",
        "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary",
        cond do
          @current? ->
            "bg-primary/10 font-semibold text-primary"

          true ->
            "text-base-content/80 hover:bg-base-200"
        end
      ]}
    >
      <.icon name={@icon} class="size-[18px] shrink-0" />
      <span class="flex-1">{Gettext.gettext(ReportesCmWeb.Gettext, @label)}</span>
      <span
        :if={@badge && Map.get(@counts, @badge, 0) > 0}
        id={"nav-#{@key}-count"}
        class="rounded-full bg-warning px-1.5 text-xs font-semibold text-white tabular-nums"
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
        aria-label={gettext("System theme")}
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
        aria-label={gettext("Light theme")}
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
        aria-label={gettext("Dark theme")}
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
