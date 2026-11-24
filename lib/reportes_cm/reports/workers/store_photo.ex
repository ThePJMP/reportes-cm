defmodule ReportesCm.Reports.Workers.StorePhoto do
  @moduledoc """
  Downloads the photo from WAHA, stores it in `Storage` and enqueues `ForwardPhotos`. Idempotent
  by `message_id`: a repeated delivery does not download again.
  """
  use Oban.Worker, queue: :default, max_attempts: 5

  require Ash.Query

  alias ReportesCm.Reports.ReportPhoto
  alias ReportesCm.Reports.Workers.ForwardPhotos
  alias ReportesCm.Setup.Organization
  alias ReportesCm.{Storage, WhatsApp.Waha}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"org_id" => org_id, "message_id" => message_id} = args}) do
    org = Ash.get!(Organization, org_id, authorize?: false)

    if stored?(org, message_id) do
      :ok
    else
      key = key(org, message_id, args["mimetype"])

      with {:ok, data} <- Waha.download(org, args["url"]),
           :ok <- Storage.put(key, data),
           {:ok, _} <- create(org, args, key),
           {:ok, _} <- Oban.insert(forward_job(org, args["chat_id"])) do
        :ok
      end
    end
  end

  def forward_job(org, chat_id),
    do:
      ForwardPhotos.new(%{org_id: org.id, chat_id: chat_id},
        unique: [period: 30, states: [:available, :scheduled, :retryable]]
      )

  defp stored?(org, message_id) do
    ReportPhoto
    |> Ash.Query.filter(organization_id == ^org.id and message_id == ^message_id)
    |> Ash.exists?(authorize?: false)
  end

  defp create(org, args, key) do
    {:ok, received_at, _} = DateTime.from_iso8601(args["received_at"])

    Ash.create(
      ReportPhoto,
      %{
        organization_id: org.id,
        message_id: args["message_id"],
        chat_id: args["chat_id"],
        storage_key: key,
        mimetype: args["mimetype"],
        received_at: received_at
      },
      authorize?: false
    )
  end

  # WhatsApp keys contain "@" and "_": their hash is used.
  defp key(org, message_id, "image/" <> subtype) do
    hash = :crypto.hash(:sha256, message_id) |> Base.url_encode64(padding: false)
    "photos/#{org.id}/#{hash}.#{String.replace(subtype, ~r/[^a-z0-9]/, "")}"
  end
end
