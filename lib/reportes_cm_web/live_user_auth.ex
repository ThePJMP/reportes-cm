defmodule ReportesCmWeb.LiveUserAuth do
  @moduledoc """
  Helpers for authenticating users in LiveViews.
  """

  import Phoenix.Component
  use ReportesCmWeb, :verified_routes

  # This is used for nested liveviews to fetch the current user.
  # To use, place the following at the top of that liveview:
  # on_mount {ReportesCmWeb.LiveUserAuth, :current_user}
  def on_mount(:current_user, _params, session, socket) do
    {:cont, AshAuthentication.Phoenix.LiveSession.assign_new_resources(socket, session)}
  end

  def on_mount(:set_locale, _params, _session, socket) do
    Gettext.put_locale(ReportesCmWeb.Gettext, ReportesCm.Setup.language())
    {:cont, socket}
  end

  def on_mount(:live_user_optional, _params, _session, socket) do
    if socket.assigns[:current_user] do
      {:cont, socket}
    else
      {:cont, assign(socket, :current_user, nil)}
    end
  end

  def on_mount(:live_user_required, _params, _session, socket) do
    if socket.assigns[:current_user] do
      {:cont, socket}
    else
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/sign-in")}
    end
  end

  # Overview and campuses: the admin, or (demo mode only) a read-only visitor.
  def on_mount(:live_workspace, params, session, socket) do
    if ReportesCm.Demo.Mode.enabled?() do
      case socket.assigns[:current_user] do
        nil ->
          {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/demo")}

        _user ->
          {:cont,
           socket
           |> assign(:nav_counts, ReportesCm.AdminSummary.counts())
           |> Phoenix.LiveView.attach_hook(:demo_read_only, :handle_event, &demo_event/3)}
      end
    else
      on_mount(:live_admin_required, params, session, socket)
    end
  end

  # Configuration screens: admins, or (demo mode) visitors who may look but never touch:
  # the views render sanitized sample data and every event is refused here.
  def on_mount(:live_demo_readonly, params, session, socket) do
    if ReportesCm.Demo.Mode.enabled?() do
      case socket.assigns[:current_user] do
        nil ->
          {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/demo")}

        _user ->
          {:cont,
           socket
           |> assign(:nav_counts, ReportesCm.AdminSummary.counts())
           |> Phoenix.LiveView.attach_hook(:demo_read_only, :handle_event, &demo_blocked/3)}
      end
    else
      on_mount(:live_admin_required, params, session, socket)
    end
  end

  # Onboarding and anything else admin-only is not reachable in demo mode, for anyone.
  def on_mount(:live_admin_required, _params, _session, socket) do
    if ReportesCm.Demo.Mode.enabled?() do
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/admin")}
    else
      admin_required(socket)
    end
  end

  # Setup wizard: open only while no admin exists.
  def on_mount(:live_setup_or_admin, params, session, socket) do
    if ReportesCm.Accounts.admin_exists?() or ReportesCm.Demo.Mode.enabled?(),
      do: on_mount(:live_admin_required, params, session, socket),
      else: {:cont, assign(socket, :current_user, nil)}
  end

  def on_mount(:live_no_user, _params, _session, socket) do
    if socket.assigns[:current_user] do
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/")}
    else
      {:cont, assign(socket, :current_user, nil)}
    end
  end

  defp admin_required(socket) do
    case socket.assigns[:current_user] do
      %{role: :admin} -> {:cont, assign(socket, :nav_counts, ReportesCm.AdminSummary.counts())}
      nil -> {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/sign-in")}
      _ -> {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/")}
    end
  end

  # Backend guard: whatever the page renders, writes never reach the LiveView handlers.
  defp demo_blocked(_event, _params, socket),
    do:
      {:halt,
       Phoenix.LiveView.put_flash(socket, :error, "Not available in the demo environment.")}

  defp demo_event(event, _params, socket) do
    if event in ReportesCm.Demo.Mode.allowed_events() do
      {:cont, socket}
    else
      {:halt,
       Phoenix.LiveView.put_flash(socket, :error, "Not available in the demo environment.")}
    end
  end
end
