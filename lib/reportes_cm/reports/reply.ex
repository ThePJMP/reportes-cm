defmodule ReportesCm.Reports.Reply do
  @moduledoc "Lo que el bot contesta en el grupo. Puro; nunca incluye teléfonos."

  @days ~w(lunes martes miércoles jueves viernes sábado domingo)
  @months ~w(enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre)

  def captured(%{campus: campus, date: date, values: values, correction?: correction?}, mapping) do
    parts =
      for c <- mapping.categories, n = values[c.cm_id], n not in [nil, 0], do: "#{c.name} #{n}"

    total = if correction?, do: [], else: ["Total #{values |> Map.values() |> Enum.sum()}"]
    icon = if correction?, do: "✏️", else: "✅"

    "#{icon} #{campus.name}, #{long_date(date)}\n" <> Enum.join(parts ++ total, " · ")
  end

  @doc "Mensaje para el grupo: lo mismo que la confirmación, más quién reportó (solo nombre)."
  def group(resolution, mapping, reporter) do
    by = if reporter, do: "\nReportó: #{safe(reporter)}", else: ""
    captured(resolution, mapping) <> by
  end

  def needs_review(review) do
    name = safe(review[:campus] && review.campus.name) || safe(review[:group]) || "tu reporte"
    reasons = Enum.map(review.reasons, &reason(&1, review))
    Enum.join(["⚠️ No pude capturar #{name}:" | reasons], "\n")
  end

  @doc "Aviso cuando un tope impide leer el mensaje con IA."
  def limit(:too_long),
    do: "Tu mensaje es muy largo. Envía solo el reporte, con el nombre de tu grupo."

  def limit(_),
    do: "Hoy recibí muchos mensajes tuyos y no pude leer este. Un admin lo revisará."

  defp reason(:unknown_group, review) do
    written = if review[:group], do: " («#{safe(review.group)}»)", else: ""

    "No reconocí el grupo#{written}. Empieza tu reporte con el nombre de tu grupo y vuelve a enviarlo."
  end

  defp reason(:other_campus, %{own_campuses: own}),
    do:
      "Tu cuenta está asignada a #{Enum.map_join(own, ", ", &safe(&1.name))}. " <>
        "Un admin revisará si puedes reportar a otro campus."

  defp reason(:total_mismatch, %{sum: sum, total: total}),
    do: "Los números no cuadran: sumé #{sum} pero el total dice #{total}. Corrígelo y reenvía."

  defp reason(:unknown_role, %{unknown_roles: roles}),
    do: "No reconocí #{Enum.map_join(roles, ", ", &"«#{safe(&1)}»")}. Un admin lo va a revisar."

  defp reason(:invalid_date, _),
    do: "La fecha no es válida (futura o de hace más de 14 días). Revísala y reenvía."

  defp long_date(date) do
    "#{Enum.at(@days, Date.day_of_week(date) - 1)} #{date.day} de #{Enum.at(@months, date.month - 1)}"
  end

  # El texto viene del líder: se tapan secuencias que parecen teléfonos.
  defp safe(nil), do: nil
  defp safe(text), do: String.replace(text, ~r/\+?\d[\d\s-]{6,}\d/, "…")
end
