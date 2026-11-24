defmodule ReportesCm.AdminSummary do
  @moduledoc "Números del panel admin: lo que espera una acción y la actividad reciente."

  require Ash.Query

  alias ReportesCm.Reports.Report
  alias ReportesCm.Setup.{Leader, SynonymSuggestion}

  @doc "Contadores del menú: líderes por autorizar y reportes por revisar (revisión + fallidos) y sinónimos sugeridos."
  def counts do
    %{
      leaders: count(Leader |> Ash.Query.filter(status == :pending)),
      review:
        count(Report |> Ash.Query.filter(status in [:needs_review, :failed])) +
          count(SynonymSuggestion |> Ash.Query.filter(status == :pending)),
      failed: count(Report |> Ash.Query.filter(status == :failed))
    }
  end

  @doc "Reportes recibidos en los últimos 7 días y los 8 más recientes con su líder."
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
      |> Ash.Query.filter(fragment("? && ?", chat_ids, ^chats))
      |> Ash.read!(authorize?: false)
      |> Enum.flat_map(fn l -> Enum.map(l.chat_ids, &{&1, l.name}) end)
      |> Map.new()

    %{
      week: count(Report |> Ash.Query.filter(received_at >= ^since)),
      recent: Enum.map(recent, &{&1, names[&1.chat_id]})
    }
  end

  defp count(query), do: Ash.count!(query, authorize?: false)
end
