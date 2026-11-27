defmodule ReportesCm.Assistant.Insights do
  @moduledoc "Resource with no data of its own: generic read actions that wrap `Metrics`."
  use Ash.Resource, otp_app: :reportes_cm, domain: ReportesCm.Assistant

  alias ReportesCm.Assistant.Queries

  actions do
    action :network_status, :map do
      argument :week, :date,
        description: "Any date in the week to report; default: last complete week."

      argument :category, :string,
        description: "Category name or synonym; adds that category's network-wide figures."

      run fn input, ctx ->
        a = input.arguments
        call(ctx.actor, &Queries.network_status(&1, a[:week], a[:category]))
      end
    end

    action :campus_health, :map do
      argument :campus, :string, allow_nil?: false, description: "Campus name or alias."

      argument :week, :date,
        description: "Any date in the week to report; default: last complete week."

      run fn input, ctx ->
        a = input.arguments
        call(ctx.actor, &Queries.campus_health(&1, a.campus, a[:week]))
      end
    end

    action :weekly_series, :map do
      argument :campus, :string, allow_nil?: false, description: "Campus name or alias."

      argument :weeks, :integer,
        allow_nil?: false,
        constraints: [min: 1, max: 26],
        description: "Number of calendar weeks, 1 to 26."

      argument :category, :string, description: "Category name or synonym; omit for attendance."

      argument :week, :date,
        description: "Any date in the newest week; default: last complete week."

      run fn input, ctx ->
        a = input.arguments
        call(ctx.actor, &Queries.weekly_series(&1, a.campus, a.weeks, a[:category], a[:week]))
      end
    end

    action :recent_reports, :map do
      argument :campus, :string, allow_nil?: false, description: "Campus name or alias."

      argument :limit, :integer,
        default: 10,
        constraints: [min: 1, max: 20],
        description: "Number of texts, 1 to 20 (default 10)."

      argument :week, :date,
        description: "Any date in the SERVICE week to read; default: last 14 weeks."

      run fn input, ctx ->
        a = input.arguments
        call(ctx.actor, &Queries.recent_reports(&1, a.campus, a[:limit] || 10, a[:week]))
      end
    end

    action :declining_campuses, :map do
      argument :week, :date,
        description: "Any date in the week to report; default: last complete week."

      run fn input, ctx ->
        call(ctx.actor, fn actor -> Queries.declining_campuses(actor, input.arguments[:week]) end)
      end
    end

    action :missing_reports, :map do
      argument :week, :date,
        description: "Any date in the week to report; default: last complete week."

      run fn input, ctx ->
        call(ctx.actor, fn actor -> Queries.missing_reports(actor, input.arguments[:week]) end)
      end
    end

    action :network_overview, :map do
      argument :week, :date,
        description:
          "Any date in the week to report; default: last complete week. Not in the future."

      run fn input, ctx ->
        call(ctx.actor, &Queries.network_overview(&1, input.arguments[:week]))
      end
    end

    action :network_trend, :map do
      argument :week, :date,
        description:
          "Any date in the newest week; default: last complete week. Not in the future."

      argument :weeks, :integer,
        default: 12,
        constraints: [min: 1, max: 26],
        description: "Number of calendar weeks, 1 to 26 (default 12)."

      argument :category, :string, description: "Category name or synonym; omit for attendance."

      run fn input, ctx ->
        a = input.arguments
        call(ctx.actor, &Queries.network_trend(&1, a[:week], a[:weeks] || 12, a[:category]))
      end
    end

    action :categories, :map do
      run fn _input, ctx -> call(ctx.actor, &Queries.categories/1) end
    end
  end

  # No actor means no data: an error, not an empty answer.
  defp call(nil, _fun),
    do:
      {:error,
       Ash.Error.Action.InvalidArgument.exception(
         field: :actor,
         message: "An authenticated user is required"
       )}

  defp call(actor, fun), do: fun.(actor)
end
