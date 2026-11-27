defmodule ReportesCm.Reports.WeeklySummary do
  @moduledoc """
  Weekly summary text for the group, for the last complete week
  (Monday–Sunday in the organization's zone). Only aggregates and
  campus names: never phones or leader names.
  """
  use Gettext, backend: ReportesCmWeb.Gettext
  require Ash.Query

  alias ReportesCm.{Metrics, Reports.CmRecord}
  alias ReportesCm.Setup.{Campus, Category}

  @months [
    dgettext_noop("bot", "Jan"),
    dgettext_noop("bot", "Feb"),
    dgettext_noop("bot", "Mar"),
    dgettext_noop("bot", "Apr"),
    dgettext_noop("bot", "May."),
    dgettext_noop("bot", "Jun"),
    dgettext_noop("bot", "Jul"),
    dgettext_noop("bot", "Aug"),
    dgettext_noop("bot", "Sep"),
    dgettext_noop("bot", "Oct"),
    dgettext_noop("bot", "Nov"),
    dgettext_noop("bot", "Dec")
  ]

  @doc "Summary text, or `nil` if there is no data for that week."
  def build(org, today) do
    monday = Date.add(Metrics.monday(local_noon(today, org.timezone), org.timezone), -7)
    cats = read(Category, org)
    names = for c <- read(Campus, org), c.active, into: %{}, do: {c.cm_id, c.name}

    weeks =
      CmRecord |> read(org) |> Metrics.weekly(cats, org.timezone) |> Map.take(Map.keys(names))

    net = Metrics.network(weeks, monday)

    if net.captured == [],
      do: nil,
      else: ReportesCm.Reports.Lang.run(org, fn -> text(net, names, cats) end)
  end

  defp read(resource, org),
    do: resource |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(authorize?: false)

  defp local_noon(date, tz),
    do: DateTime.new!(date, ~T[12:00:00], tz) |> DateTime.shift_zone!("Etc/UTC")

  # WhatsApp format: *bold*, _italic_, lists with "- ". Sections separated by a blank line.
  defp text(net, names, cats) do
    t = net.totals
    missing = for {id, name} <- names, id not in net.captured, do: name

    # Only campuses that recorded this week are classified here: a stale one is "no attendance record".
    states =
      net.campuses
      |> Enum.filter(fn {_, m} -> m.recorded_this_week end)
      |> Enum.group_by(fn {_, m} -> m.health end, fn {id, m} -> {names[id], m} end)

    [
      dgettext("bot", "📊 *Weekly summary*\n_%{range}_", range: range(net.monday)),
      dgettext("bot", "*Total attendance: %{n}*", n: n(t.asistencia)) <>
        vs(net.comparison),
      parts(t.parts, cats),
      dgettext("bot", "*%{reported} of %{total} campuses reported*",
        reported: length(net.captured),
        total: map_size(names)
      ),
      section(
        "⚪",
        dgettext("bot", "No attendance record"),
        missing |> Enum.sort() |> Enum.map(&"- #{&1}")
      ),
      group("🔴", dgettext("bot", "Deteriorating"), states[:deteriorating]),
      group("🟠", dgettext("bot", "Under watch"), states[:watch]),
      group("🔵", dgettext("bot", "Recovering"), states[:recovering]),
      group("🟢", dgettext("bot", "Strong"), states[:strong])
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
    # Presentation is separate from availability: only counted and money categories are listed.
    shown =
      for c <- cats, Metrics.bucket(c) || c.format == "currency", into: MapSet.new(), do: c.cm_id

    parts
    |> Enum.filter(fn {id, _} -> id in shown end)
    |> Enum.map(fn {id, v} -> {names[id], v} end)
    |> Enum.sort()
    |> Enum.map_join("\n", fn {name, v} -> "- #{name}: #{n(v)}" end)
  end

  defp delta(%{diff: diff}) when diff != 0,
    do: " (#{if diff > 0, do: "▲", else: "▼"} #{n(abs(diff))})"

  defp delta(_), do: ""

  # Like for like: only campuses with attendance in both weeks, so a missing campus is no "drop".
  defp vs(nil), do: ""

  defp vs(%{diff: diff, pct: pct, campuses: campuses}) do
    args = [arrow: if(diff >= 0, do: "▲", else: "▼"), diff: signed(diff), n: campuses]

    "\n" <>
      if pct,
        do:
          dgettext(
            "bot",
            "_%{arrow} %{diff} (%{pct}%) vs previous week · campuses with a record in both weeks: %{n}_",
            [pct: signed(pct)] ++ args
          ),
        else:
          dgettext(
            "bot",
            "_%{arrow} %{diff} vs previous week · campuses with a record in both weeks: %{n}_",
            args
          )
  end

  defp signed(v), do: "#{if v >= 0, do: "+", else: "−"}#{n(abs(v))}"
  defp n(v), do: v |> round() |> Integer.to_string()

  defp range(monday) do
    sunday = Date.add(monday, 6)

    dgettext("bot", "%{m1} %{d1} – %{m2} %{d2}",
      m1: Gettext.dgettext(ReportesCmWeb.Gettext, "bot", Enum.at(@months, monday.month - 1)),
      d1: monday.day,
      m2: Gettext.dgettext(ReportesCmWeb.Gettext, "bot", Enum.at(@months, sunday.month - 1)),
      d2: sunday.day
    )
  end
end
