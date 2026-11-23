defmodule ReportesCm.Secrets do
  use AshAuthentication.Secret

  def secret_for(
        [:authentication, :tokens, :signing_secret],
        ReportesCm.Accounts.User,
        _opts,
        _context
      ) do
    Application.fetch_env(:reportes_cm, :token_signing_secret)
  end
end
