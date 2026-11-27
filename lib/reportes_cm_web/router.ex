defmodule ReportesCmWeb.Router do
  use ReportesCmWeb, :router

  use AshAuthentication.Phoenix.Router

  import AshAuthentication.Plug.Helpers

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ReportesCmWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :load_from_session
    plug ReportesCmWeb.Plugs.DemoVisitorScope
    plug ReportesCmWeb.Plugs.RequireSetup
    plug ReportesCmWeb.Plugs.SetLocale
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :load_from_bearer
    plug :set_actor, :user
  end

  scope "/", ReportesCmWeb do
    pipe_through :browser

    ash_authentication_live_session :authenticated_routes,
      on_mount_prepend: [{ReportesCmWeb.LiveUserAuth, :set_locale}] do
      # in each liveview, add one of the following at the top of the module:
      #
      # If an authenticated user must be present:
      # on_mount {ReportesCmWeb.LiveUserAuth, :live_user_required}
      #
      # If an authenticated user *may* be present:
      # on_mount {ReportesCmWeb.LiveUserAuth, :live_user_optional}
      #
      # If an authenticated user must *not* be present:
      # on_mount {ReportesCmWeb.LiveUserAuth, :live_no_user}

      live "/admin/settings", Admin.SettingsLive
      live "/admin/organization", Admin.OrganizationLive
      live "/admin/onboarding", Admin.OnboardingLive
      live "/admin", Admin.DashboardLive
      live "/assistant", AssistantLive
      live "/admin/leaders", Admin.MappingLive, :leaders
      live "/admin/campuses", Admin.CampusesLive
      live "/admin/campuses/:name", Admin.CampusLive
      live "/admin/users", Admin.UsersLive
      live "/admin/review", Admin.MappingLive, :review
      live "/admin/config", Admin.MappingLive, :config
    end
  end

  scope "/", ReportesCmWeb do
    pipe_through :browser

    get "/", PageController, :home
    get "/demo", PageController, :demo
    auth_routes AuthController, ReportesCm.Accounts.User, path: "/auth"

    sign_out_route AuthController, "/sign-out",
      overrides: [ReportesCmWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.Default]

    # Remove these if you'd like to use your own authentication views
    sign_in_route reset_path: "/reset",
                  auth_routes_prefix: "/auth",
                  on_mount: [{ReportesCmWeb.LiveUserAuth, :live_no_user}],
                  overrides: [
                    ReportesCmWeb.AuthOverrides,
                    AshAuthentication.Phoenix.Overrides.Default
                  ]

    # Remove this if you do not want to use the reset password feature
    reset_route auth_routes_prefix: "/auth",
                overrides: [
                  ReportesCmWeb.AuthOverrides,
                  AshAuthentication.Phoenix.Overrides.Default
                ]

    # Remove this if you do not use the confirmation strategy
    confirm_route ReportesCm.Accounts.User, :confirm_new_user,
      auth_routes_prefix: "/auth",
      overrides: [ReportesCmWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.Default]

    # Remove this if you do not use the magic link strategy.
    magic_sign_in_route(ReportesCm.Accounts.User, :magic_link,
      auth_routes_prefix: "/auth",
      overrides: [ReportesCmWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.Default]
    )
  end

  # No pipeline: no session, no visitor, no auth. For load balancer / container health checks.
  scope "/", ReportesCmWeb do
    get "/health", PageController, :health
  end

  scope "/webhooks", ReportesCmWeb do
    pipe_through :api

    post "/waha", WahaWebhookController, :create
  end

  # Other scopes may use custom stacks.
  # scope "/api", ReportesCmWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:reportes_cm, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: ReportesCmWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
