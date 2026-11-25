defmodule ReportesCm.Reports.FirstContact do
  @moduledoc """
  What the bot does with someone not yet authorized: stores their message (no AI), tries to
  guess which group they report for by comparing with campus names and aliases, and replies.
  At most `@max_held` stored messages per person; after that they are silently ignored, so
  the bot replies at most `@max_held` times. The admin confirms the group on authorizing.
  """
  use Gettext, backend: ReportesCmWeb.Gettext
  require Ash.Query

  alias ReportesCm.Reports
  alias ReportesCm.Reports.Lang
  alias ReportesCm.Reports.Resolver
  alias ReportesCm.Setup
  alias ReportesCm.Setup.Campus
  alias ReportesCm.WhatsApp.Waha

  @max_held 3
  @max_words 6

  def handle(org, leader, message) do
    if Reports.held_count(org, leader.chat_ids) < @max_held do
      campuses = campuses_in(org, message.text)

      with {:ok, _} <- Reports.hold_message(org, message) do
        leader = leader |> load_asked() |> remember(campuses) |> load_asked()
        Lang.run(org, fn -> reply(org, leader, message, campuses) end)
      end
    end

    :ok
  end

  # Active campuses whose name or alias appears (1 to 6 consecutive words) in the text.
  def campuses_in(org, text) do
    words = String.split(text)

    grams =
      for size <- 1..@max_words,
          chunk <- Enum.chunk_every(words, size, 1, :discard),
          into: MapSet.new(),
          do: Resolver.normalize(Enum.join(chunk, " "))

    org
    |> campuses()
    |> Enum.filter(fn c ->
      Enum.any?([c.name | c.aliases], &(&1 != "" and Resolver.normalize(&1) in grams))
    end)
  end

  defp campuses(org),
    do:
      Campus
      |> Ash.Query.filter(organization_id == ^org.id and active == true)
      |> Ash.read!(authorize?: false)

  defp load_asked(leader),
    do: Ash.load!(leader, [:asked_campus_ids], authorize?: false)

  defp remember(leader, []), do: leader

  defp remember(leader, campuses) do
    ids = Enum.map(campuses, & &1.id)

    if Enum.sort(ids) == Enum.sort(leader.asked_campus_ids),
      do: leader,
      else:
        Setup.request_leader_campuses!(leader, %{requested_campus_ids: ids}, authorize?: false)
  end

  defp reply(org, _leader, message, [_ | _] = found) do
    names = found |> Enum.map(& &1.name) |> Enum.join(", ")

    say(
      org,
      message,
      dgettext(
        "bot",
        "I received your message about %{names}. An administrator will authorize you and I will publish it.",
        names: names
      )
    )
  end

  # Already gave their group before: nothing is repeated.
  defp reply(_org, %{asked_campus_ids: [_ | _]}, _message, []), do: :ok

  defp reply(org, _leader, message, []) do
    say(
      org,
      message,
      dgettext(
        "bot",
        "Hi, which group are you reporting for? Send me its code (for example \"%{example}\"). Your message is kept until an administrator authorizes you.",
        example: example(org)
      )
    )
  end

  defp example(org), do: org |> campuses() |> List.first() |> then(&((&1 && &1.name) || "GP 001"))

  defp say(org, message, text), do: Waha.send_text(org, message.chat_id, text, message.message_id)
end
