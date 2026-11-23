defmodule ReportesCm.Accounts do
  use Ash.Domain,
    otp_app: :reportes_cm

  resources do
    resource ReportesCm.Accounts.Token
    resource ReportesCm.Accounts.User
  end
end
