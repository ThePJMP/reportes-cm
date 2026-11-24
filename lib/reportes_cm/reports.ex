defmodule ReportesCm.Reports do
  use Ash.Domain, otp_app: :reportes_cm

  require Ash.Query

  alias ReportesCm.Reports.Report
  alias ReportesCm.Reports.Workers.StorePhoto
  alias ReportesCm.WhatsApp.Webhook.{Message, Photo}

  resources do
    resource ReportesCm.Reports.Report
    resource ReportesCm.Reports.ReportRecord
    resource ReportesCm.Reports.CmRecord
    resource ReportesCm.Reports.ReportPhoto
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

  @confirm_window_hours 24

  @doc """
  «sí» (hasta 3 palabras) confirma el último reporte del chat que espera confirmación de
  cifras atípicas: se publica directo, sin volver a la IA. → `:confirmed | :none`.
  """
  def confirm_pending(org, %Message{chat_id: chat_id, text: text, received_at: at}) do
    words = String.split(text)
    since = DateTime.add(at, -@confirm_window_hours * 3600)

    with true <-
           length(words) <= 3 and ReportesCm.Reports.Resolver.normalize(hd(words ++ [""])) == "si",
         [report | _] <-
           Report
           |> Ash.Query.filter(
             organization_id == ^org.id and chat_id == ^chat_id and
               status == :needs_confirmation and received_at > ^since
           )
           |> Ash.Query.sort(received_at: :desc)
           |> Ash.Query.limit(1)
           |> Ash.read!(authorize?: false) do
      report
      |> Ash.update!(%{review: Map.put(report.review || %{}, "confirmed", true)},
        authorize?: false
      )
      |> Ash.update!(%{}, action: :release, authorize?: false)

      :confirmed
    else
      _ -> :none
    end
  end

  @max_held_text 1000

  @doc """
  Guarda sin procesar el mensaje de alguien aún no autorizado (texto recortado).
  → `{:ok, report}` si es nuevo, `:error` si ya estaba (entrega repetida) o falló.
  """
  def hold_message(org, %Message{} = msg) do
    attrs = %{
      organization_id: org.id,
      message_id: msg.message_id,
      chat_id: msg.chat_id,
      sender: msg.sender,
      text: String.slice(msg.text, 0, @max_held_text),
      received_at: msg.received_at
    }

    case Ash.create(Report, attrs, action: :hold, authorize?: false) do
      {:ok, report} -> {:ok, report}
      {:error, _} -> :error
    end
  end

  @doc "Pasa al flujo normal los mensajes retenidos de ese líder. → cuántos."
  def release_held(leader) do
    held =
      Report
      |> Ash.Query.filter(
        organization_id == ^leader.organization_id and status == :held and
          chat_id in ^leader.chat_ids
      )
      |> Ash.read!(authorize?: false)

    for r <- held, do: Ash.update!(r, %{}, action: :release, authorize?: false)
    length(held)
  end

  @doc "Cuántos mensajes retenidos tienen esos chats."
  def held_count(org, chat_ids) do
    Report
    |> Ash.Query.filter(organization_id == ^org.id and status == :held and chat_id in ^chat_ids)
    |> Ash.count!(authorize?: false)
  end

  @doc "Encola la descarga y el guardado de una foto. Idempotente por `message_id`."
  def receive_photo(org, %Photo{} = photo) do
    Oban.insert(
      StorePhoto.new(
        %{
          org_id: org.id,
          message_id: photo.message_id,
          chat_id: photo.chat_id,
          url: photo.url,
          mimetype: photo.mimetype,
          received_at: DateTime.to_iso8601(photo.received_at)
        },
        unique: [period: :infinity, keys: [:org_id, :message_id]]
      )
    )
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
