defmodule ReportesCm.Assistant.Insights do
  @moduledoc "Resource with no data of its own: generic read actions that wrap `Metrics`."
  use Ash.Resource, otp_app: :reportes_cm, domain: ReportesCm.Assistant

  alias ReportesCm.Assistant.Queries

  actions do
    action :network_status, :map do
      argument :week, :date, description: "Lunes de la semana; por defecto la última completa."

      argument :category, :string,
        description:
          "Nombre de una categoría (p. ej. salvations): agrega su total de toda la red."

      run fn input, ctx ->
        a = input.arguments
        call(ctx.actor, &Queries.network_status(&1, a[:week], a[:category]))
      end
    end

    action :campus_health, :map do
      argument :campus, :string, allow_nil?: false, description: "Nombre o alias del campus."

      run fn input, ctx ->
        call(ctx.actor, fn actor -> Queries.campus_health(actor, input.arguments.campus) end)
      end
    end

    action :weekly_series, :map do
      argument :campus, :string, allow_nil?: false
      argument :weeks, :integer, allow_nil?: false, constraints: [min: 1]
      argument :category, :string, description: "Nombre de una categoría; vacío = asistencia."

      run fn input, ctx ->
        a = input.arguments
        call(ctx.actor, &Queries.weekly_series(&1, a.campus, a.weeks, a[:category]))
      end
    end

    action :recent_reports, :map do
      argument :campus, :string, allow_nil?: false
      argument :limit, :integer, allow_nil?: false, constraints: [min: 1]

      run fn input, ctx ->
        call(
          ctx.actor,
          &Queries.recent_reports(&1, input.arguments.campus, input.arguments.limit)
        )
      end
    end

    action :declining_campuses, :map do
      argument :week, :date

      run fn input, ctx ->
        call(ctx.actor, fn actor -> Queries.declining_campuses(actor, input.arguments[:week]) end)
      end
    end

    action :missing_reports, :map do
      argument :week, :date

      run fn input, ctx ->
        call(ctx.actor, fn actor -> Queries.missing_reports(actor, input.arguments[:week]) end)
      end
    end
  end

  # No actor means no data: an error, not an empty answer.
  defp call(nil, _fun), do: {:error, "Se requiere un usuario autenticado"}
  defp call(actor, fun), do: fun.(actor)
end
