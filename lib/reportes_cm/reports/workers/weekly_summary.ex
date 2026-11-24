defmodule ReportesCm.Reports.Workers.WeeklySummary do
  @moduledoc """
  Hourly cron. If it is the organization's configured day (`summary_day`) and
  it is 8:00 local, syncs the CM history and sends the summary to the group.
  `args: %{"force" => true}` sends it regardless of day and hour.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  require Logger

  alias ReportesCm.ChurchMetrics.History
  alias ReportesCm.Reports.WeeklySummary
  alias ReportesCm.Setup.Organization
  alias ReportesCm.WhatsApp.Waha

  @hour 8

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"org_id" => org_id}, scheduled_at: at}) do
    send_summary(Ash.get!(Organization, org_id, authorize?: false), at)
    :ok
  end

  # The cron only dispatches: one job per organization, so a failure does not repeat the others.
  def perform(%Oban.Job{args: args, scheduled_at: at}) do
    for org <- Ash.read!(Organization, authorize?: false),
        org.report_chat_id,
        args["force"] || due?(org, at),
        do: Oban.insert!(new(%{org_id: org.id}, scheduled_at: at))

    :ok
  end

  @doc "Is it time to send the summary now? `summary_day`: 0 = Sunday."
  def due?(%{summary_day: nil}, _at), do: false

  def due?(org, at) do
    local = DateTime.shift_zone!(at, org.timezone)
    rem(Date.day_of_week(local), 7) == org.summary_day and local.hour == @hour
  end

  defp send_summary(org, at) do
    with {:ok, _} <- History.sync(org, History.recent()),
         text when is_binary(text) <-
           WeeklySummary.build(org, DateTime.to_date(DateTime.shift_zone!(at, org.timezone))),
         {:ok, _} <- Waha.send_text(org, org.report_chat_id, text, nil) do
      :ok
    else
      nil -> Logger.info("Resumen semanal: sin datos de la semana")
      {:error, error} -> raise "Resumen semanal falló: #{inspect(error)}"
    end
  end
end
