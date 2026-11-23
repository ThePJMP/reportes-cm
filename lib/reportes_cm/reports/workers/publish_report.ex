defmodule ReportesCm.Reports.Workers.PublishReport do
  @moduledoc """
  Publica en Church Metrics solo los registros pendientes. Cuando todos quedan
  `:posted`, el reporte pasa a `:posted` y se contesta en el grupo.
  """
  use Oban.Worker, queue: :default, max_attempts: 5

  require Logger

  alias ReportesCm.ChurchMetrics.Client
  alias ReportesCm.Reports.{Mapping, Reply, Report}
  alias ReportesCm.Setup.Leaders
  alias ReportesCm.WhatsApp.Waha

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"report_id" => id}}) do
    report = Ash.get!(Report, id, load: [:organization, :records], authorize?: false)

    if report.status == :posted do
      :ok
    else
      mapping = Mapping.load(report.organization)
      creds = %{email: report.organization.cm_email, api_key: report.organization.cm_api_key}

      errors =
        for %{status: :pending} = record <- report.records,
            {:error, reason} <- [publish(creds, mapping, record)],
            do: reason

      case errors do
        [] -> finish(report, mapping)
        [reason | _] -> {:error, reason}
      end
    end
  end

  defp publish(creds, mapping, record) do
    campus = Enum.find(mapping.campuses, &(&1.cm_id == record.campus_cm_id))

    body = %{
      campus_id: record.campus_cm_id,
      category_id: record.category_cm_id,
      service_time_id: record.service_time_cm_id,
      service_date_time: "#{record.date}T#{campus.time_of_day}Z",
      service_timezone: campus.cm_timezone,
      value: record.value,
      replaces: true
    }

    with {:ok, %{"id" => cm_id}} <- Client.create_record(creds, body) do
      Ash.update!(record, %{cm_record_id: cm_id}, action: :mark_posted, authorize?: false)
      :ok
    end
  end

  defp finish(report, mapping) do
    report = Ash.update!(report, %{status: :posted}, authorize?: false)
    Oban.insert!(ReportesCm.Reports.Workers.SyncHistory.new(%{}))

    Oban.insert!(
      ReportesCm.Reports.Workers.StorePhoto.forward_job(report.organization, report.chat_id)
    )

    correction? = report.extraction["is_correction"] == true

    report.records
    |> Enum.group_by(&{&1.campus_cm_id, &1.date})
    |> Enum.each(fn {{campus_cm_id, date}, records} ->
      resolution = %{
        campus: Enum.find(mapping.campuses, &(&1.cm_id == campus_cm_id)),
        date: date,
        values: Map.new(records, &{&1.category_cm_id, &1.value}),
        correction?: correction?
      }

      send_text(report, report.chat_id, Reply.captured(resolution, mapping), report.message_id)
      announce(report, resolution, mapping)
    end)
  end

  # Si el líder reportó por privado, el resumen también se publica en el grupo.
  defp announce(%{organization: org, chat_id: chat_id} = report, resolution, mapping) do
    group = org.report_chat_id

    if group && group != chat_id do
      name = Leaders.find_by_chat(org.id, chat_id) |> then(&(&1 && &1.name))
      send_text(report, group, Reply.group(resolution, mapping, name), nil)
    end
  end

  defp send_text(report, chat_id, text, reply_to) do
    case Waha.send_text(report.organization, chat_id, text, reply_to) do
      {:ok, _} -> :ok
      {:error, error} -> Logger.warning("No se pudo contestar en WhatsApp: #{inspect(error)}")
    end
  end
end
