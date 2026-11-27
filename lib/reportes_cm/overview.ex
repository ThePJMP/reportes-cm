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
  @max_few_data 10

  @doc """
  Also returns the size of what was cut: `celebrate_total` / `accompany_total` count every campus
  matching the criterion (the lists keep only the first `@max_*`), and `few_data_campuses` lists
  up to #{@max_few_data} of the `few_data` campuses by name.
  """
  def build(%{campuses: campuses, monday: monday, totals: totals} = net, missing) do
    this_week = Enum.filter(campuses, &(&1[:monday] == monday and Map.has_key?(&1, :current)))
    cmp = net[:comparison]

    celebrate =
      this_week
      |> Enum.filter(&(&1[:change] && &1.change.diff > 0 && &1.change.strong?))
      |> Enum.sort_by(& &1.change.diff, :desc)

    accompany =
      this_week
      |> Enum.filter(&(&1.health in [:deteriorating, :watch]))
      |> Enum.sort_by(&(&1[:avg_diff_pct] || 0))

    few_data = Enum.filter(this_week, &(&1.health in [:no_history, :incomplete]))

    %{
      headline: %{
        total: totals[:asistencia] || 0,
        compared: if(cmp, do: cmp.campuses, else: 0),
        reported: length(this_week),
        missing: length(missing),
        delta: if(cmp, do: cmp.diff, else: 0),
        delta_pct: cmp && cmp.pct
      },
      celebrate: Enum.take(celebrate, @max_celebrate),
      celebrate_total: length(celebrate),
      accompany: Enum.take(accompany, @max_accompany),
      accompany_total: length(accompany),
      few_data: length(few_data),
      few_data_campuses: few_data |> Enum.sort_by(& &1.name) |> Enum.take(@max_few_data),
      missing: missing
    }
  end
end
