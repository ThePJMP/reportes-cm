defmodule ReportesCm.Reports.Workers.SyncHistory do
  @moduledoc """
  Mirrors the Church Metrics history locally. The daily cron fetches it all;
  after each publication (`recent: true`) only the latest weeks. Idempotent.
  """
  use Oban.Worker, queue: :default, max_attempts: 3, unique: [period: 300]

  alias ReportesCm.ChurchMetrics.History
  alias ReportesCm.Setup.Organization

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    since = if args["recent"], do: History.recent(), else: nil

    errors =
      for org <- Ash.read!(Organization, authorize?: false),
          org.cm_email,
          {:error, reason} <- [if(since, do: History.sync(org, since), else: History.sync(org))],
          do: reason

    if errors == [], do: :ok, else: {:error, hd(errors)}
  end

  import Ecto.Query, only: [from: 2]

  @doc """
  State of the latest full import: `:importing`, `{:failed, reason}`, or `:idle`
  (never queued, or finished). `recent: true` jobs are ignored.
  """
  def status do
    job =
      ReportesCm.Repo.one(
        from j in Oban.Job,
          where:
            j.worker == ^Oban.Worker.to_string(__MODULE__) and
              fragment("?->>'recent' IS DISTINCT FROM 'true'", j.args),
          order_by: [desc: j.id],
          limit: 1
      )

    case job do
      %{state: s} when s in ~w(available scheduled executing retryable) -> :importing
      %{state: "discarded", errors: errors} -> {:failed, last_error(errors)}
      _ -> :idle
    end
  end

  defp last_error([_ | _] = errors),
    do: errors |> List.last() |> Map.get("error", "") |> String.slice(0, 160)

  defp last_error(_), do: ""
end
