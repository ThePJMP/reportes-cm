defmodule ReportesCm.Accounts do
  use Ash.Domain,
    otp_app: :reportes_cm

  require Ash.Query

  alias ReportesCm.Accounts.User

  resources do
    resource ReportesCm.Accounts.Token
    resource ReportesCm.Accounts.User
  end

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
end
