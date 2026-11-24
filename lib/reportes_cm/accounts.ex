defmodule ReportesCm.Accounts do
  use Ash.Domain,
    otp_app: :reportes_cm

  require Ash.Query

  alias ReportesCm.Accounts.User

  resources do
    resource ReportesCm.Accounts.Token
    resource ReportesCm.Accounts.User
  end

  @doc "¿Ya hay un administrador? Mientras no, el asistente de configuración está abierto."
  def admin_exists? do
    User |> Ash.Query.filter(admin == true) |> Ash.exists?(authorize?: false)
  end

  @doc "Crea el primer admin desde el asistente; falla si ya existe uno."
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
  Crea (o promueve y cambia la contraseña de) un administrador del sistema.
  No hay registro público: esta es la forma de dar de alta usuarios.
  """
  def ensure_admin!(email, password) when is_binary(password) and byte_size(password) >= 8 do
    hashed = Bcrypt.hash_pwd_salt(password)

    case User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false) do
      nil ->
        Ash.Seed.seed!(User, %{
          email: email,
          hashed_password: hashed,
          confirmed_at: DateTime.utc_now(),
          admin: true
        })

      user ->
        Ash.Seed.update!(user, %{hashed_password: hashed, admin: true})
    end
  end

  @doc """
  Crea o actualiza un pastor (no admin) con los campus (ids de `campuses`) que puede ver.
  No degrada a un admin existente: devuelve `{:error, :is_admin}`.
  """
  def ensure_pastor(email, password, campus_ids)
      when is_binary(password) and byte_size(password) >= 8 and is_list(campus_ids) do
    hashed = Bcrypt.hash_pwd_salt(password)

    case User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false) do
      nil ->
        {:ok,
         Ash.Seed.seed!(User, %{
           email: email,
           hashed_password: hashed,
           confirmed_at: DateTime.utc_now(),
           admin: false,
           campus_ids: campus_ids
         })}

      %{admin: true} ->
        {:error, :is_admin}

      user ->
        {:ok, Ash.Seed.update!(user, %{hashed_password: hashed, campus_ids: campus_ids})}
    end
  end

  def ensure_pastor!(email, password, campus_ids) do
    {:ok, user} = ensure_pastor(email, password, campus_ids)
    user
  end
end
