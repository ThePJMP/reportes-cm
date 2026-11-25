defmodule ReportesCm.Demo.Stories do
  @moduledoc """
  Demo leader messages. `notes(group, week)` returns the texts of the reports a group sent that
  week (0, 1 or 2); `[]` means no report at all. Each text is what a leader would type in
  WhatsApp: short, informal, with invented first names and no phones or emails.

  Three layers: scripted lines per profile (the story each zone tells), multi-week
  storylines (a sick relative, a lost job…) and neutral filler. Deterministic.
  """
  alias ReportesCm.Demo.{Curves, Zones}

  @weeks 14
  @names ~w(James Maria David Sarah Michael Jessica Daniel Ashley Chris Priya Marcus Elena Tyler Grace Kevin Naomi Andre Hannah Luis Rachel)

  # {week, text}; {n1}/{n2} are two invented members of the group.
  @scripts %{
    declining: [
      {6, "Some families are moving out of the neighborhood, rent keeps going up."},
      {9, "Pretty tired this month, work has been crazy. {n1} and {n2} couldn't make it again."},
      {11, "Low turnout again. I'm exhausted, feels like I'm doing this alone."},
      {13, "Thinking of taking a short break after the holidays."}
    ],
    closed: [
      {5, "Good night, same faithful group. We talked about the Gospel of John."},
      {8, "Same faithful people. The study went deep."},
      {11, "Everybody knows everybody, we're like family."}
    ],
    burnout: [
      {4,
       "Great turnout again. Honestly I've been hosting, leading and cooking for two years. Not sure how long I can keep this pace."},
      {9, "Full house tonight. I'm tired. I need someone to help me lead."},
      {12, "Almost cancelled this week, I was burnt out. The group carried me."}
    ],
    ghost: [
      {5, "Host is traveling, small group tonight."},
      {10, "Holidays coming up, we might skip a week or two."}
    ],
    spike: [
      {7,
       "Block party night! We invited the whole building. 35 people, and three prayed to receive Christ."},
      {8, "Following up with the three who prayed on Thursday. Two want to start a study."}
    ],
    newborn: [
      {9, "First night of our new group! Six people showed up."},
      {11, "Eight tonight. People are already asking when we meet again."},
      {13, "Nine people. We're finding a rhythm."}
    ],
    steady: []
  }

  # Growing and strong zones: each group gets its own telling, so two groups of one profile
  # share a few practices (the real pattern) but never the same words. Picked by the group's
  # rank among the groups of its profile.
  @variants %{
    growing: [
      [
        {2,
         "We started eating together first, 6:30, then the study at 7:30. People stay way longer now."},
        {4,
         "Assigned {n2} as greeter. Someone at the door every week, learns names, sits with newcomers."},
        {6,
         "{n1} came for the first time, invited by a coworker. I text every first-timer the next day and invite them to dinner at my place."},
        {8,
         "Two new couples from the building came tonight. We're running out of couch space, might need to split soon."},
        {11,
         "Honestly {n2} could lead a group of their own. I've been letting them lead the discussion for a month, coaching after."},
        {13, "27 people tonight, adults and kids! Had to borrow chairs from the neighbor."}
      ],
      [
        {2,
         "New goal for the group: everybody invites one neighbor or coworker a month. We keep the list on the fridge."},
        {4,
         "Parents with little kids kept leaving early, so {n1}'s teenager now runs a kids corner in the bedroom. Parents stayed until 10 tonight."},
        {6,
         "{n1} brought a friend from the gym. We call every visitor within a day and ask what they're looking for."},
        {8,
         "Three new faces tonight, all asked personally by members. The living room is packed, talking about splitting in the spring."},
        {10,
         "We rotate the host every month now so nobody burns out, and newcomers see different homes."},
        {11,
         "Asked {n2} to co-lead for a month. We prep on Tuesdays and I give feedback after. Ready to start a second group."},
        {13,
         "Biggest night yet, 26 people. Most of the new ones came because a member personally asked them."}
      ]
    ],
    strong: [
      [
        {5,
         "Great night, 20 people. Kids upstairs, adults downstairs. Dinner at 6:30 keeps everyone here."},
        {8,
         "{n2} and I are rotating who leads. I coach them after the study, so the group doesn't depend on me."},
        {10, "Offering was generous tonight, we're collecting for a family in need."},
        {12, "{n1} wants to start serving in the kids ministry."}
      ],
      [
        {5, "Full house tonight. We cook in shifts so the host isn't stuck in the kitchen."},
        {8, "Handed the study to {n2} tonight and just listened. Best discussion in weeks."},
        {10,
         "Collected for a family who lost their apartment. Everyone chipped in without being asked."},
        {12, "{n1} asked about serving with the youth group."}
      ]
    ]
  }

  # Storylines: {offset from start week, text}; {name} is the person the story is about.
  @storylines [
    [
      {0, "{name}'s mom is in the hospital. We prayed for her tonight."},
      {1, "A few of us visited {name}'s mom at the hospital. She's stable."},
      {2, "{name}'s mom is home now. So thankful."}
    ],
    [
      {0, "{name} lost their job this week. The group is helping with the resume."},
      {1, "Two of us sent {name} job leads. There's an interview Monday."},
      {2, "{name} got the job! Big celebration tonight."}
    ],
    [
      {0, "{name} wants to get baptized. Asking the pastor about dates."},
      {1, "Meeting with {name} this Saturday to talk about baptism."}
    ],
    [
      {0, "{name}, our host, is moving at the end of the month. We need a new place to meet."},
      {1, "Looking at a new apartment for the group. {name} is helping us look."},
      {2, "New place worked great, a bit smaller though."}
    ],
    [
      {0, "{name} came for the first time, invited by a coworker."},
      {1, "{name} came back and brought a friend."},
      {2, "{name} asked how to join the group officially."}
    ],
    [
      {0, "{name} has missed three weeks. Texting to check in."},
      {1, "Talked with {name}. Going through a rough time at work. We're staying close."}
    ],
    [{0, "{name} got engaged! The group went nuts."}]
  ]

  @neutral [
    "Good night, same faithful group.",
    "Nice turnout. We went through the study and prayed together.",
    "Quiet night, good conversations after the study.",
    "We shared dinner first, then did the discussion questions.",
    "Everything went well tonight.",
    "Kids were loud but happy, lol.",
    "Prayed for the neighborhood and for each other.",
    "Good discussion on the passage, a few really honest answers.",
    "Wraped up late tonite, people didnt want to leave.",
    "We did worship with the guitar, it went good.",
    "Rainy night but people still showed up.",
    "Ate way too much pizza.",
    "Study was on forgiveness. Heavy but good.",
    "Short meeting tonight, a couple people were traveling.",
    "Prayer time went long, in a good way.",
    "Nothing special to report, just a steady week.",
    "Had to move to a smaller room, the AC died.",
    "Taking notes on prayer requests, will follow up.",
    "We celebrated a birthday with cake after the study.",
    "Good vibes tonight, people opened up more than usual."
  ]

  @neutral_es [
    "Hermanos, gracias a Dios por una noche hermosa. Oramos por las familias de la comunidad.",
    "Buena reunión, compartimos la cena y luego el estudio.",
    "Tiempo de oración muy bonito esta noche, gracias a Dios.",
    "Nos reunimos pocos pero con mucho ánimo."
  ]

  @followups [
    "Correction: we had one more adult than I wrote.",
    "Forgot to say, we also took an offering for the food pantry.",
    "Also, someone asked about baptism.",
    "Sorry, the kids number was off by one.",
    "Forgot to mention we prayed for the whole building.",
    "One more thing: we need more chairs next week."
  ]

  def notes(%{n: n, profile: profile} = group, week) when week in 0..13 do
    if Curves.value(group, :attendance, week, @weeks) == nil do
      []
    else
      fixed = scripted(profile, n, week) ++ story(n, week)

      base =
        cond do
          fixed != [] -> fixed
          h(n, :rep, week, 100) < 78 -> [neutral(group, week)]
          true -> []
        end

      extra =
        if base != [] and h(n, :two, week, 100) < 25, do: [pick(@followups, n, week)], else: []

      Enum.take(base ++ extra, 2)
    end
  end

  defp scripted(profile, n, week) do
    for {w, text} <- script(profile, n), w == week, do: fill(text, n)
  end

  defp script(profile, n) do
    case @variants do
      %{^profile => versions} ->
        rank =
          Zones.groups() |> Enum.filter(&(&1.profile == profile and &1.n < n)) |> length()

        Enum.at(versions, rem(rank, length(versions)))

      _ ->
        Map.fetch!(@scripts, profile)
    end
  end

  defp story(n, week) do
    first = h(n, :s1, 0, length(@storylines))
    second = rem(first + 1 + h(n, :s2, 0, length(@storylines) - 1), length(@storylines))

    for {idx, slot} <- [{first, 1}, {second, 2}],
        lines = Enum.at(@storylines, idx),
        start = h(n, {:start, slot}, 0, @weeks - length(lines) + 1),
        {offset, text} <- lines,
        start + offset == week do
      String.replace(text, "{name}", Enum.at(@names, h(n, {:name, slot}, 0, 20)))
    end
  end

  defp neutral(%{zone: "Corona", n: n}, week), do: pick(@neutral_es, n, week)
  defp neutral(%{n: n}, week), do: pick(@neutral, n, week)

  defp fill(text, n) do
    text
    |> String.replace("{n1}", Enum.at(@names, h(n, :nm1, 0, 20)))
    |> String.replace("{n2}", Enum.at(@names, rem(h(n, :nm1, 0, 20) + 1 + h(n, :nm2, 0, 19), 20)))
  end

  defp pick(list, n, week), do: Enum.at(list, h(n, :pick, week, length(list)))
  defp h(n, tag, w, m), do: :erlang.phash2({n, tag, w}, m)
end
