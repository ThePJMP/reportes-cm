defmodule ReportesCm.Reports.Workers.ForwardPhotos do
  @moduledoc """
  Reenvía al grupo las fotos de un chat que ya tienen reporte publicado. Una foto
  se liga al reporte `:posted` del mismo chat más cercano en el tiempo (hasta
  `@window` minutos). Sin reporte todavía, queda pendiente: `PublishReport` vuelve
  a encolar este job cuando publica.
  """
  use Oban.Worker, queue: :default, max_attempts: 5

  require Ash.Query

  alias ReportesCm.Reports.{Mapping, Report, ReportPhoto}
  alias ReportesCm.Setup.Organization
  alias ReportesCm.{Storage, WhatsApp.Waha}

  # shortcut: ventana fija de 30 min; hacerla configurable si algún grupo reporta más tarde.
  @window 30 * 60

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"org_id" => org_id, "chat_id" => chat_id}}) do
    org = Ash.get!(Organization, org_id, authorize?: false)

    if org.report_chat_id do
      mapping = Mapping.load(org)

      errors =
        for photo <- pending(org, chat_id),
            report = report_for(org, photo),
            {:error, reason} <- [forward(org, photo, report, mapping)],
            do: reason

      if errors == [], do: :ok, else: {:error, hd(errors)}
    else
      :ok
    end
  end

  defp pending(org, chat_id) do
    ReportPhoto
    |> Ash.Query.filter(
      organization_id == ^org.id and chat_id == ^chat_id and is_nil(forwarded_at)
    )
    |> Ash.Query.sort(received_at: :asc)
    |> Ash.read!(authorize?: false)
  end

  defp report_for(org, photo) do
    from = DateTime.add(photo.received_at, -@window)
    to = DateTime.add(photo.received_at, @window)

    Report
    |> Ash.Query.filter(
      organization_id == ^org.id and chat_id == ^photo.chat_id and status == :posted and
        received_at >= ^from and received_at <= ^to
    )
    |> Ash.Query.load(:records)
    |> Ash.read!(authorize?: false)
    |> Enum.map(&{abs(DateTime.diff(&1.received_at, photo.received_at)), &1})
    |> Enum.filter(fn {diff, _} -> diff <= @window end)
    |> Enum.min_by(&elem(&1, 0), fn -> nil end)
    |> then(&(&1 && elem(&1, 1)))
  end

  defp forward(org, photo, report, mapping) do
    with {:ok, data} <- Storage.get(photo.storage_key),
         {:ok, _} <-
           Waha.send_image(
             org,
             org.report_chat_id,
             data,
             photo.mimetype,
             caption(report, mapping)
           ) do
      Ash.update!(photo, %{}, action: :mark_forwarded, authorize?: false)
      :ok
    end
  end

  defp caption(report, mapping) do
    names =
      report.records
      |> Enum.map(& &1.campus_cm_id)
      |> Enum.uniq()
      |> Enum.map(fn id -> Enum.find_value(mapping.campuses, &(&1.cm_id == id && &1.name)) end)
      |> Enum.reject(&is_nil/1)

    "📷 " <> Enum.join(names, ", ")
  end
end
