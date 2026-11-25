defmodule ReportesCm.Reports.Workers.WeeklySummary do
  @moduledoc """
  Hourly cron. If it is the organization's configured day (`summary_day`) and
  it is 8:00 local, syncs the CM history and sends the summary: to the WhatsApp group when one is
  set, otherwise by email to the active admins.
  `args: %{"force" => true}` sends it regardless of day and hour.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  import Swoosh.Email
  require Ash.Query
  require Logger

  alias ReportesCm.ChurchMetrics.History
  alias ReportesCm.Mailer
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
         :ok <- deliver(org, text) do
      :ok
    else
      nil -> Logger.info("Resumen semanal: sin datos de la semana")
      {:error, error} -> raise "Resumen semanal falló: #{inspect(error)}"
    end
  end

  defp deliver(%{report_chat_id: chat} = org, text) when is_binary(chat) do
    with {:ok, _} <- Waha.send_text(org, chat, text, nil), do: :ok
  end

  defp deliver(org, text) do
    admins =
      ReportesCm.Accounts.User
      |> Ash.Query.filter(role == :admin and active == true)
      |> Ash.read!(authorize?: false)

    for admin <- admins do
      new()
      |> from({org.name, "noreply@example.com"})
      |> to(to_string(admin.email))
      |> subject(String.split(text, "\n", parts: 2) |> hd() |> plain())
      |> text_body(plain(text))
      |> Mailer.deliver!()
    end

    :ok
  end

  # The text is WhatsApp markup (*bold*, _italic_): an email shows it as plain lines.
  defp plain(text) do
    text
    |> String.replace("*", "")
    |> String.split("\n")
    |> Enum.map_join("\n", &(&1 |> String.trim_leading("_") |> String.trim_trailing("_")))
  end
end
