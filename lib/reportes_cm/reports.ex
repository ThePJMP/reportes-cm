defmodule ReportesCm.Reports do
  use Ash.Domain, otp_app: :reportes_cm

  alias ReportesCm.Reports.Report
  alias ReportesCm.WhatsApp.Webhook.Message

  resources do
    resource ReportesCm.Reports.Report
    resource ReportesCm.Reports.ReportRecord
    resource ReportesCm.Reports.CmRecord
  end

  @doc """
  Guarda el mensaje y encola `ParseReport`. Idempotente por `message_id`:
  una entrega repetida devuelve el reporte existente sin encolar otra vez.
  """
  def receive_message(org, %Message{} = msg) do
    attrs = %{
      organization_id: org.id,
      message_id: msg.message_id,
      chat_id: msg.chat_id,
      sender: msg.sender,
      text: msg.text,
      received_at: msg.received_at
    }

    case Ash.create(Report, attrs, action: :receive, authorize?: false) do
      {:ok, report} -> {:ok, report}
      {:error, error} -> existing(org, msg.message_id) || {:error, error}
    end
  end

  # Dos entregas simultáneas: la que pierde la carrera choca con la identidad única.
  defp existing(org, message_id) do
    case Ash.get(Report, %{organization_id: org.id, message_id: message_id},
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, %Report{} = report} -> {:ok, report}
      _ -> nil
    end
  end
end
