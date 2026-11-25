defmodule ReportesCm.AdminSummary do
  @moduledoc "Admin panel numbers: what awaits action and recent activity."

  require Ash.Query

  alias ReportesCm.Reports.Report
  alias ReportesCm.Setup.{Leader, SynonymSuggestion}

  @doc """
  Menu data: leaders to authorize, reports to review (review + failed), suggested names (`names`)
  and whether WhatsApp is on (without it the Leaders and Review entries are hidden).
  """
  def counts do
    %{
      whatsapp: ReportesCm.Setup.Organization.whatsapp?(org()),
      leaders: count(Leader |> Ash.Query.filter(status == :pending)),
      review: count(Report |> Ash.Query.filter(status in [:needs_review, :failed])),
      names: count(SynonymSuggestion |> Ash.Query.filter(status == :pending)),
      failed: count(Report |> Ash.Query.filter(status == :failed))
    }
  end

  @doc "Reports received in the last 7 days and the 8 most recent with their leader."
  def activity do
    since = DateTime.add(DateTime.utc_now(), -7, :day)

    recent =
      Report
      |> Ash.Query.sort(received_at: :desc)
      |> Ash.Query.limit(8)
      |> Ash.read!(authorize?: false)

    chats = Enum.map(recent, & &1.chat_id)

    names =
      Leader
      |> Ash.Query.filter(exists(identifiers, kind == :chat and value in ^chats))
      |> Ash.read!(authorize?: false)
      |> Enum.flat_map(fn l -> Enum.map(l.chat_ids, &{&1, l.name}) end)
      |> Map.new()

    %{
      week: count(Report |> Ash.Query.filter(received_at >= ^since)),
      recent: Enum.map(recent, &{&1, names[&1.chat_id]})
    }
  end

  defp org, do: ReportesCm.Setup.Organization |> Ash.read!(authorize?: false) |> List.first()

  defp count(query), do: Ash.count!(query, authorize?: false)
end
