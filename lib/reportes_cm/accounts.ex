defmodule ReportesCm.Accounts do
  use Ash.Domain,
    otp_app: :reportes_cm

  require Ash.Query

  alias ReportesCm.Accounts.User

  resources do
    resource ReportesCm.Accounts.Token
    resource ReportesCm.Accounts.User
  end

  @doc "Is there an administrator yet? Until there is, the setup wizard stays open."
  def admin_exists? do
    User |> Ash.Query.filter(role == :admin and active == true) |> Ash.exists?(authorize?: false)
  end

  @doc "Creates the first admin from the wizard; fails if one already exists."
  def create_first_admin(email, password) do
    cond do
      admin_exists?() -> {:error, :already_set_up}
      not valid_email?(email) -> {:error, :invalid_email}
      not (is_binary(password) and byte_size(password) >= 8) -> {:error, :weak_password}
      true -> {:ok, ensure_admin!(email, password)}
    end
  end

  defp valid_email?(e), do: is_binary(e) and Regex.match?(~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, e)

  @doc """
  Creates (or promotes and resets the password of) a system administrator.
  There is no public sign-up: this is how users are added.
  """
  def ensure_admin!(email, password) when is_binary(password) and byte_size(password) >= 8 do
    {:ok, user} = ensure_user(email, password, :admin, [])
    user
  end

  @doc """
  Creates or updates a user with `role` and the campuses (ids from `campuses`) they can see.
  Does not demote an existing admin: returns `{:error, :is_admin}`.
  """
  def ensure_user(email, password, role, campus_ids)
      when is_binary(password) and byte_size(password) >= 8 and is_list(campus_ids) and
             role in [:admin, :coordinator, :viewer] do
    hashed = Bcrypt.hash_pwd_salt(password)
    # Running this for an admin is the recovery path, so it also reactivates them.
    flags = if role == :admin, do: %{role: :admin, active: true}, else: %{role: role}

    case User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false) do
      nil ->
        {:ok,
         Ash.Seed.seed!(
           User,
           Map.merge(flags, %{
             email: email,
             hashed_password: hashed,
             confirmed_at: DateTime.utc_now(),
             campus_ids: campus_ids
           })
         )}

      %{role: :admin} when role != :admin ->
        {:error, :is_admin}

      user ->
        attrs = %{hashed_password: hashed}
        # An admin keeps full access, so campus_ids is only set for non-admins.
        attrs = if role == :admin, do: attrs, else: Map.put(attrs, :campus_ids, campus_ids)
        {:ok, Ash.Seed.update!(user, Map.merge(flags, attrs))}
    end
  end

  @doc "Creates or updates a pastor (viewer); see `ensure_user/4`."
  def ensure_pastor(email, password, campus_ids),
    do: ensure_user(email, password, :viewer, campus_ids)

  def ensure_pastor!(email, password, campus_ids) do
    {:ok, user} = ensure_pastor(email, password, campus_ids)
    user
  end

  @doc "All users, for an admin actor; empty for anyone else."
  def list_users(actor), do: User |> Ash.Query.sort(:email) |> Ash.read!(actor: actor)

  @doc "Admin only: creates a confirmed user from form params (email, password, role, campus_ids)."
  def create_user(actor, params) do
    User |> Ash.Changeset.for_create(:admin_create, params, actor: fresh(actor)) |> Ash.create()
  end

  @doc "Admin only: changes role, campus_ids and active; never leaves zero active admins."
  def update_user(actor, user, params) do
    user |> Ash.Changeset.for_update(:admin_update, params, actor: fresh(actor)) |> Ash.update()
  end

  # The policies check the actor struct in memory; an open tab may hold one that was
  # demoted or deactivated since. A user no longer in the DB becomes nil (forbidden).
  defp fresh(%User{id: id}) do
    case Ash.get(User, id, authorize?: false) do
      {:ok, user} -> user
      _ -> nil
    end
  end

  defp fresh(_), do: nil

  @doc "Is this user an administrator?"
  def admin?(%{role: :admin}), do: true
  def admin?(_), do: false
end
