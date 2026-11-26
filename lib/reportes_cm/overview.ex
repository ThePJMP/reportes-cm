defmodule ReportesCm.Overview do
  @moduledoc """
  What the admin overview shows, derived from `Assistant.Queries.network_status/3`
  (per-campus `summary` maps) and the campuses without a report.

  - `headline`: network total for the week and, from `net.comparison` (`Metrics.comparison/3`, the
    single like-for-like calculation), the change over the campuses that recorded attendance both
    this week and the previous one, so a missing campus never looks like a drop.
  - `celebrate`: campuses that grew, biggest gain in people first (people, not %, so small campuses
    do not win on noise).
  - `accompany`: campuses falling below their own average, with the reason in numbers.
  - `few_data`: campuses without enough history to judge: neither good nor bad news.
  """

  @max_celebrate 3
  @max_accompany 5

  def build(%{campuses: campuses, monday: monday, totals: totals} = net, missing) do
    this_week = Enum.filter(campuses, &(&1[:monday] == monday and Map.has_key?(&1, :current)))
    cmp = net[:comparison]

    %{
      headline: %{
        total: totals[:asistencia] || 0,
        compared: if(cmp, do: cmp.campuses, else: 0),
        reported: length(this_week),
        missing: length(missing),
        delta: if(cmp, do: cmp.diff, else: 0),
        delta_pct: cmp && cmp.pct
      },
      celebrate:
        this_week
        |> Enum.filter(&(&1[:change] && &1.change.diff > 0 && &1.change.strong?))
        |> Enum.sort_by(& &1.change.diff, :desc)
        |> Enum.take(@max_celebrate),
      accompany:
        this_week
        |> Enum.filter(&(&1.health in [:deteriorating, :watch]))
        |> Enum.sort_by(&(&1[:avg_diff_pct] || 0))
        |> Enum.take(@max_accompany),
      few_data: Enum.count(this_week, &(&1.health in [:no_history, :incomplete])),
      missing: missing
    }
  end
end
