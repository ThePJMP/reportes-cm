defmodule ReportesCm.Reports.Checks do
  @moduledoc """
  Queries that help decide about an already-read report: which earlier report
  a correction refers to, what the values were before, and whether a figure is unusual for the campus.
  Thresholds belong to the organization (`correction_window_days`, `outlier_factor`, `outlier_min_weeks`).
  """
  import Ecto.Query

  alias ReportesCm.Repo

  @recent_weeks 8
  # Below this a figure is never considered unusual (2 to 6 surprises nobody).
  @min_suspect 10

  @doc """
  Date of the last report published by that chat for that campus, within the
  organization's correction window. `nil` if none.
  """
  def prior_date(org, chat_id, campus_cm_id) do
    since = DateTime.add(DateTime.utc_now(), -org.correction_window_days * 86_400)

    Repo.one(
      from rr in "report_records",
        join: r in "reports",
        on: r.id == rr.report_id,
        where:
          r.organization_id == type(^org.id, :binary_id) and r.chat_id == ^chat_id and
            rr.campus_cm_id == ^campus_cm_id and rr.status == "posted" and
            rr.inserted_at > ^since,
        order_by: [desc: rr.inserted_at],
        limit: 1,
        select: rr.date
    )
  end

  @doc "Last value published per category for that campus and date, excluding `report_id`."
  def previous_values(org, report_id, campus_cm_id, date) do
    from(rr in "report_records",
      join: r in "reports",
      on: r.id == rr.report_id,
      where:
        r.organization_id == type(^org.id, :binary_id) and
          rr.report_id != type(^report_id, :binary_id) and
          rr.campus_cm_id == ^campus_cm_id and rr.date == ^date and rr.status == "posted",
      order_by: [asc: rr.inserted_at],
      select: {rr.category_cm_id, rr.value}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Figures in `values` (`%{category_cm_id => n}`) far above the campus's usual:
  more than `outlier_factor` times the median of the recent weeks before `date`.
  Without `outlier_min_weeks` weeks of history, no judgment is made. → `[%{category_cm_id, value, usual}]`.
  """
  def outliers(org, campus_cm_id, date, values) do
    # Compare by service date: CM's week_reference can sit one above History.week_reference/1.
    monday = DateTime.new!(ReportesCm.Metrics.monday_of(date), ~T[00:00:00])

    history =
      from(c in "cm_records",
        where:
          c.organization_id == type(^org.id, :binary_id) and c.campus_cm_id == ^campus_cm_id and
            c.service_at < ^monday and c.category_cm_id in ^Map.keys(values),
        group_by: [c.category_cm_id, c.week_reference],
        select: {c.category_cm_id, c.week_reference, sum(c.value)}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), &{elem(&1, 1), elem(&1, 2)})

    for {category, value} <- values,
        weeks = Map.get(history, category, []),
        length(weeks) >= org.outlier_min_weeks,
        usual = recent_median(weeks),
        value >= @min_suspect and value > org.outlier_factor * usual,
        do: %{category_cm_id: category, value: value, usual: round(usual)}
  end

  defp recent_median(weeks) do
    sorted =
      weeks
      |> Enum.sort_by(&elem(&1, 0), :desc)
      |> Enum.take(@recent_weeks)
      |> Enum.map(&(&1 |> elem(1) |> to_number()))
      |> Enum.sort()

    mid = div(length(sorted), 2)

    if rem(length(sorted), 2) == 1,
      do: Enum.at(sorted, mid),
      else: (Enum.at(sorted, mid - 1) + Enum.at(sorted, mid)) / 2
  end

  defp to_number(%Decimal{} = d), do: Decimal.to_float(d)
  defp to_number(n), do: n
end
