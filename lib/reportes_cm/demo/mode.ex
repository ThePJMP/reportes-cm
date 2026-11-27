defmodule ReportesCm.Demo.Mode do
  @moduledoc """
  Public demonstration mode (`DEMO_MODE=true`). Off by default: normal installations are unaffected.

  When on, the backend (not just the menu) is read-only for visitors:

    * each visitor gets their own ephemeral pastor-level user (`visitor!/0`), so conversation
      history is never shared and no admin policy ever applies to them;
    * the workspace LiveViews (overview, campuses) only accept the events in `allowed_events/0`;
      the configuration screens (names, organization, AI and limits, users) render *sanitized
      sample data* (`sample_org/0`, `sample_users/1`, never the stored credentials or other
      visitors) and accept no events at all (`ReportesCmWeb.LiveUserAuth`, `:live_demo_readonly`);
      onboarding and the WhatsApp-only screens (leaders, review) stay unreachable;
    * outbound calls to Church Metrics and WhatsApp are refused (`request/1`), the WhatsApp
      webhook is a 404 and no sync jobs are scheduled;
    * assistant limits are lower (`Assistant.Budget`).

  Use it only against a database that holds synthetic data (`mix reportes.demo --demo`).
  """
  require Ash.Query

  alias ReportesCm.Accounts.User
  alias ReportesCm.Setup.Campus

  # Events the workspace pages may handle: filters and map only, no writes.
  @allowed_events ~w(filter mode no_report map ask new_conversation cancel trend_view trend_pick)

  def enabled?, do: Application.get_env(:reportes_cm, :demo_mode, false) == true

  def allowed_events, do: @allowed_events

  @doc "Synthetic organization/WhatsApp configuration shown read-only in demo mode."
  def sample_org do
    %{
      "name" => "Demo Church",
      "language" => "en",
      "currency" => "USD",
      "timezone" => "America/New_York",
      "cm_email" => "demo@example.invalid",
      "waha_url" => "https://waha.example.invalid",
      "waha_session" => "demo",
      "report_chat_id" => "000000000000@g.us",
      "summary_day" => 1,
      "correction_window_days" => 14,
      "outlier_factor" => 5,
      "outlier_min_weeks" => 8,
      "publish_notes" => false
    }
  end

  @doc "Fixed fictitious accounts for the Users screen (never the real `users` table)."
  def sample_users(campus_ids) do
    [
      %{
        id: "demo-admin",
        email: "admin@demo.invalid",
        role: :admin,
        active: true,
        campus_ids: []
      },
      %{
        id: "demo-viewer-1",
        email: "pastor@demo.invalid",
        role: :viewer,
        active: true,
        campus_ids: Enum.take(campus_ids, 5)
      },
      %{
        id: "demo-viewer-2",
        email: "former@demo.invalid",
        role: :viewer,
        active: false,
        campus_ids: Enum.take(campus_ids, 2)
      }
    ]
  end

  @doc "Every outbound HTTP call to a real account goes through here."
  def request(req_opts) do
    if enabled?(), do: {:error, :demo_read_only}, else: Req.request(req_opts)
  end

  defp active_campus_ids do
    Campus
    |> Ash.Query.filter(active == true)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
  end

  @doc """
  A visitor's campus scope is a snapshot taken when they arrived: one created before the
  synthetic dataset was loaded keeps an empty scope. Demo mode only, and only for the viewer
  visitors this module creates, this brings it up to date. Conversations and quotas are untouched.
  """
  def sync_visitor(%User{role: :viewer, email: email} = user) do
    ids = active_campus_ids()

    if enabled?() and visitor_email?(email) and Enum.sort(user.campus_ids) != Enum.sort(ids) do
      # Seed, like visitor!/0: the admin action refuses to run when the demo has no admin.
      Ash.Seed.update!(user, %{campus_ids: ids})
    else
      user
    end
  end

  def sync_visitor(user), do: user

  defp visitor_email?(email), do: String.match?(to_string(email), ~r/^visitor-.+@demo\.invalid$/)

  @doc "A fresh visitor: a viewer who sees every campus, with a random unusable password."
  def visitor! do
    ids = active_campus_ids()

    tag = Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)

    user =
      Ash.Seed.seed!(User, %{
        email: "visitor-#{String.downcase(tag)}@demo.invalid",
        hashed_password: Bcrypt.hash_pwd_salt(Base.encode64(:crypto.strong_rand_bytes(24))),
        confirmed_at: DateTime.utc_now(),
        role: :viewer,
        campus_ids: ids
      })

    {:ok, token, _} = AshAuthentication.Jwt.token_for_user(user)
    Ash.Resource.put_metadata(user, :token, token)
  end
end
