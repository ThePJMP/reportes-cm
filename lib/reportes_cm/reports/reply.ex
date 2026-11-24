defmodule ReportesCm.Reports.Reply do
  @moduledoc "What the bot replies in the group. Pure; never includes phones."

  use Gettext, backend: ReportesCmWeb.Gettext

  # Texts live in the "bot" domain; callers run them under `ReportesCm.Reports.Lang.run/2`.
  @days [
    dgettext_noop("bot", "Monday"),
    dgettext_noop("bot", "Tuesday"),
    dgettext_noop("bot", "Wednesday"),
    dgettext_noop("bot", "Thursday"),
    dgettext_noop("bot", "Friday"),
    dgettext_noop("bot", "Saturday"),
    dgettext_noop("bot", "Sunday")
  ]
  @months [
    dgettext_noop("bot", "January"),
    dgettext_noop("bot", "February"),
    dgettext_noop("bot", "March"),
    dgettext_noop("bot", "April"),
    dgettext_noop("bot", "May"),
    dgettext_noop("bot", "June"),
    dgettext_noop("bot", "July"),
    dgettext_noop("bot", "August"),
    dgettext_noop("bot", "September"),
    dgettext_noop("bot", "October"),
    dgettext_noop("bot", "November"),
    dgettext_noop("bot", "December")
  ]

  # `previous`: what was already published for that campus and date; a correction shows "before → now".
  def captured(
        %{campus: campus, date: date, values: values, correction?: correction?} = res,
        mapping
      ) do
    previous = Map.get(res, :previous, %{})

    parts =
      for c <- mapping.categories,
          n = values[c.cm_id],
          show?(n, before(correction?, previous, c)) do
        change(c.name, before(correction?, previous, c), n)
      end

    total =
      if correction?,
        do: [],
        else: [dgettext("bot", "Total %{n}", n: values |> Map.values() |> Enum.sum())]

    icon = if correction?, do: "✏️", else: "✅"

    "#{icon} #{campus.name}, #{long_date(date)}\n" <> Enum.join(parts ++ total, " · ")
  end

  defp before(true, previous, category), do: previous[category.cm_id]
  defp before(false, _previous, _category), do: nil

  # A zero is only shown if it changes something already published.
  defp show?(0, before), do: before not in [nil, 0]
  defp show?(_n, _before), do: true

  defp change(name, before, n) when before not in [nil, n], do: "#{name} #{before} → #{n}"
  defp change(name, _before, n), do: "#{name} #{n}"

  @doc "Message for the group: same as the confirmation, plus who reported (name only)."
  def group(resolution, mapping, reporter) do
    by =
      if reporter, do: dgettext("bot", "\nReported by: %{name}", name: safe(reporter)), else: ""

    captured(resolution, mapping) <> by
  end

  @doc "Asks to confirm unusual figures (`suspects` from `Checks.outliers`, with names)."
  def confirm(suspects) do
    lines =
      for s <- suspects,
          do:
            dgettext("bot", "• %{campus}: %{category} %{value} (usually around %{usual})",
              campus: safe(s["campus"]),
              category: s["category"],
              value: s["value"],
              usual: s["usual"]
            )

    Enum.join(
      [dgettext("bot", "⚠️ Check your report, these figures look very high:") | lines] ++
        [dgettext("bot", "If they are correct, reply *yes*. If not, send the corrected report.")],
      "\n"
    )
  end

  def needs_review(review) do
    name =
      safe(review[:campus] && review.campus.name) || safe(review[:group]) ||
        dgettext("bot", "your report")

    reasons = Enum.map(review.reasons, &reason(&1, review))
    Enum.join([dgettext("bot", "⚠️ I could not capture %{name}:", name: name) | reasons], "\n")
  end

  @doc "Notice when a limit prevents reading the message with AI."
  def limit(:too_long),
    do: dgettext("bot", "Your message is too long. Send only the report, with your group's name.")

  def limit(_),
    do:
      dgettext(
        "bot",
        "I received many messages from you today and could not read this one. An admin will review it."
      )

  defp reason(:unknown_group, review) do
    if review[:group],
      do:
        dgettext(
          "bot",
          "I did not recognize the group (\"%{group}\"). Start your report with your group's name and send it again.",
          group: safe(review.group)
        ),
      else:
        dgettext(
          "bot",
          "I did not recognize the group. Start your report with your group's name and send it again."
        )
  end

  defp reason(:other_campus, %{own_campuses: own}),
    do:
      dgettext(
        "bot",
        "Your account is assigned to %{campuses}. An admin will review whether you can report for another campus.",
        campuses: Enum.map_join(own, ", ", &safe(&1.name))
      )

  defp reason(:no_prior_report, _),
    do:
      dgettext(
        "bot",
        "I cannot find a recent report of yours for that group to correct. Send it in full."
      )

  defp reason(:total_mismatch, %{sum: sum, total: total}),
    do:
      dgettext(
        "bot",
        "The numbers do not add up: I got %{sum} but the total says %{total}. Fix it and resend.",
        sum: sum,
        total: total
      )

  defp reason(:unknown_role, %{unknown_roles: roles}),
    do:
      dgettext("bot", "I did not recognize %{roles}. An admin will review it.",
        roles: Enum.map_join(roles, ", ", &dgettext("bot", "\"%{text}\"", text: safe(&1)))
      )

  defp reason(:invalid_date, _),
    do:
      dgettext(
        "bot",
        "The date is not valid (future, or more than 14 days ago). Check it and resend."
      )

  defp long_date(date) do
    dgettext("bot", "%{weekday} %{month} %{day}",
      weekday:
        Gettext.dgettext(ReportesCmWeb.Gettext, "bot", Enum.at(@days, Date.day_of_week(date) - 1)),
      month: Gettext.dgettext(ReportesCmWeb.Gettext, "bot", Enum.at(@months, date.month - 1)),
      day: date.day
    )
  end

  # The text comes from the leader: sequences that look like phones are masked.
  defp safe(nil), do: nil
  defp safe(text), do: String.replace(text, ~r/\+?\d[\d\s-]{6,}\d/, "…")
end
