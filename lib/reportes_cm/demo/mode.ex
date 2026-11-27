defmodule ReportesCm.Demo.Mode do
  @moduledoc """
  Public demonstration mode (`DEMO_MODE=true`). Off by default: normal installations are unaffected.

  When on, the backend (not just the menu) is read-only for visitors:

    * each visitor gets their own ephemeral pastor-level user (`visitor!/0`), so conversation
      history is never shared and no admin policy ever applies to them;
    * configuration/admin LiveViews redirect, and the workspace LiveViews (overview, campuses)
      only accept the events in `allowed_events/0` (`ReportesCmWeb.LiveUserAuth`);
    * outbound calls to Church Metrics and WhatsApp are refused (`request/1`), the WhatsApp
      webhook is a 404 and no sync jobs are scheduled;
    * assistant limits are lower (`Assistant.Budget`).

  Use it only against a database that holds synthetic data (`mix reportes.demo --demo`).
  """
  require Ash.Query

  alias ReportesCm.Accounts.User
  alias ReportesCm.Setup.Campus

  # Events the workspace pages may handle: filters and map only, no writes.
  @allowed_events ~w(filter status no_report map ask new_conversation cancel trend_view trend_pick)

  def enabled?, do: Application.get_env(:reportes_cm, :demo_mode, false) == true

  def allowed_events, do: @allowed_events

  @doc "Every outbound HTTP call to a real account goes through here."
  def request(req_opts) do
    if enabled?(), do: {:error, :demo_read_only}, else: Req.request(req_opts)
  end

  @doc "A fresh visitor: a viewer who sees every campus, with a random unusable password."
  def visitor! do
    ids =
      Campus
      |> Ash.Query.filter(active == true)
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.id)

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
