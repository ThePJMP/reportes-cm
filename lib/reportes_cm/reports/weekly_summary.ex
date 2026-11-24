defmodule ReportesCm.Reports.WeeklySummary do
  @moduledoc """
  Texto del resumen semanal para el grupo, de la última semana completa
  (lunes–domingo en la zona de la organización). Solo agregados y nombres de
  campus: nunca teléfonos ni nombres de líderes.
  """
  require Ash.Query

  alias ReportesCm.{Metrics, Reports.CmRecord}
  alias ReportesCm.Setup.{Campus, Category}

  @months ~w(ene feb mar abr may jun jul ago sep oct nov dic)

  @doc "Texto del resumen, o `nil` si no hay datos de esa semana."
  def build(org, today) do
    monday = Date.add(Metrics.monday(local_noon(today, org.timezone), org.timezone), -7)
    cats = read(Category, org)
    names = for c <- read(Campus, org), c.active, into: %{}, do: {c.cm_id, c.name}

    weeks =
      CmRecord |> read(org) |> Metrics.weekly(cats, org.timezone) |> Map.take(Map.keys(names))

    net = Metrics.network(weeks, monday)
    if net.captured == [], do: nil, else: text(net, names, cats)
  end

  defp read(resource, org),
    do: resource |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)

  defp local_noon(date, tz),
    do: DateTime.new!(date, ~T[12:00:00], tz) |> DateTime.shift_zone!("Etc/UTC")

  # Formato de WhatsApp: *negrita*, _cursiva_, listas con "- ". Secciones separadas por línea en blanco.
  defp text(net, names, cats) do
    t = net.totals
    missing = for {id, name} <- names, id not in net.captured, do: name

    states =
      Enum.group_by(net.campuses, fn {_, m} -> m.health end, fn {id, m} -> {names[id], m} end)

    [
      "📊 *Resumen semanal*\n_#{range(net.monday)}_",
      "*Asistencia total: #{n(t.asistencia)}*#{vs(t.asistencia, net.previous_total)}",
      parts(t.parts, cats),
      "*Reportaron #{length(net.captured)} de #{map_size(names)} campus*",
      section("⚪", "Sin reporte", missing |> Enum.sort() |> Enum.map(&"- #{&1}")),
      group("🔴", "Deteriorándose", states[:deteriorating]),
      group("🟠", "En observación", states[:watch]),
      group("🔵", "Recuperándose", states[:recovering]),
      group("🟢", "Fuertes", states[:strong]),
      supervision(net, names)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
  end

  defp section(_icon, _title, []), do: nil
  defp section(icon, title, lines), do: "#{icon} *#{title}*\n#{Enum.join(lines, "\n")}"

  defp group(_icon, _title, nil), do: nil

  defp group(icon, title, items) do
    lines =
      items
      |> Enum.sort()
      |> Enum.map(fn {name, m} -> "- #{name}: #{n(m.current)}#{delta(m.change)}" end)

    section(icon, title, lines)
  end

  defp parts(parts, cats) do
    names = Map.new(cats, &{&1.cm_id, &1.name})

    parts
    |> Enum.map(fn {id, v} -> {names[id], v} end)
    |> Enum.sort()
    |> Enum.map_join("\n", fn {name, v} -> "- #{name}: #{n(v)}" end)
  end

  defp delta(%{diff: diff}) when diff != 0,
    do: " (#{if diff > 0, do: "▲", else: "▼"} #{n(abs(diff))})"

  defp delta(_), do: ""

  defp supervision(net, names) do
    low = for {id, %{supervision: %{status: :low}}} <- net.campuses, do: names[id]
    section("👀", "Sin supervisión constante", low |> Enum.sort() |> Enum.map(&"- #{&1}"))
  end

  defp vs(_now, prev) when prev in [0, 0.0], do: ""

  defp vs(now, prev) do
    diff = now - prev

    "\n_#{if diff >= 0, do: "▲", else: "▼"} #{signed(diff)} (#{signed(diff * 100 / prev)}%) vs semana anterior_"
  end

  defp signed(v), do: "#{if v >= 0, do: "+", else: "−"}#{n(abs(v))}"
  defp n(v), do: v |> round() |> Integer.to_string()

  defp range(monday) do
    sunday = Date.add(monday, 6)

    "#{monday.day} #{Enum.at(@months, monday.month - 1)} – #{sunday.day} #{Enum.at(@months, sunday.month - 1)}"
  end
end
