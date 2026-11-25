defmodule ReportesCm.Demo.Reports do
  @moduledoc """
  Local demo people and messages: one authorized leader per "SG NNN" campus, a few co-leaders
  and zone supervisors, and the WhatsApp reports (with their numbers) that `Demo.Stories` and
  `Demo.Curves` describe. Written straight to the database: no parser, no Oban job, no AI.
  Idempotent: leaders are found by chat id and reports by `message_id`.
  """
  require Ash.Query

  alias ReportesCm.Demo.{Curves, Stories, Zones}
  alias ReportesCm.Reports.{Report, ReportRecord}
  alias ReportesCm.Setup
  alias ReportesCm.Setup.{Campus, Category, LeaderIdentifier}

  @first ~w(Anthony Brenda Carlos Denise Edward Felicia Gregory Helen Isaac Janelle Kyle Linda Miguel Nadia Oscar Patrice Quentin Rosa Samuel Tasha)
  @last ~w(Adams Bennett Carter Dixon Ellis Foster Garcia Hayes Irving Jenkins Kelly Lopez Mitchell Nelson Ortiz Price Quinn Reyes Stone Torres)
  # Not 11 (Bay Ridge, tired leader) nor 15 (Harlem, single exhausted leader): their stories need no help.
  @co_leader_groups [3, 23, 29, 35, 7, 27]
  # Reports left for the admin to look at: {group number, week}.
  @needs_review [{5, 12}, {26, 12}]

  @doc "Seeds leaders, reports and report records for the synced \"SG NNN\" campuses."
  def seed!(org, weeks \\ 14, today \\ Date.utc_today()) do
    campuses = demo_campuses(org)
    categories = categories(org)
    leaders = seed_leaders!(org, campuses)
    thursdays = last_thursdays(today, weeks)
    existing = existing_message_ids(org)

    {reports, records} =
      for {n, campus} <- campuses,
          group = Enum.at(Zones.groups(), n - 1),
          {date, w} <- Enum.with_index(thursdays),
          {text, k} <- Enum.with_index(Stories.notes(group, w)),
          message_id = "demo-#{group.code}-#{date}-#{k}",
          not MapSet.member?(existing, message_id),
          reduce: {0, 0} do
        {r, rec} ->
          review? = k == 0 and {n, w} in @needs_review
          report = insert_report!(org, group, campus, date, k, text, message_id, review?)

          made =
            if k == 0 and not review?,
              do: records!(report, group, campus, categories, date, w, weeks),
              else: 0

          {r + 1, rec + made}
      end

    %{leaders: leaders, reports: reports, records: records}
  end

  defp demo_campuses(org) do
    Campus
    |> Ash.Query.filter(organization_id == ^org.id and active)
    |> Ash.read!(authorize?: false)
    |> Enum.sort_by(& &1.cm_id)
    |> Enum.flat_map(fn c ->
      case Regex.run(~r/^SG (\d+) /, c.name) do
        [_, n] when n != "" -> [{String.to_integer(n), c}]
        _ -> []
      end
    end)
    |> Enum.filter(fn {n, _} -> n in 1..40 end)
    |> Enum.uniq_by(&elem(&1, 0))
  end

  defp categories(org) do
    by_name =
      Category
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(authorize?: false)
      |> Map.new(&{&1.name, &1})

    for key <- Curves.keys(), c = by_name[Curves.category_name(key)], do: {key, c}
  end

  defp existing_message_ids(org) do
    Report
    |> Ash.Query.filter(organization_id == ^org.id)
    |> Ash.read!(authorize?: false)
    |> MapSet.new(& &1.message_id)
  end

  # --- people -------------------------------------------------------------------------------

  defp seed_leaders!(org, campuses) do
    by_n = Map.new(campuses)

    leaders =
      for {n, campus} <- campuses do
        ensure_leader!(org, leader_chat(n), person(n, 0), [campus.id])
      end

    co =
      for n <- @co_leader_groups, campus = by_n[n] do
        ensure_leader!(org, "1212556#{pad(n)}@c.us", person(n, 1), [campus.id])
      end

    # Each supervisor covers four neighboring zones (both groups of each).
    sup =
      for k <- 0..4 do
        ids = for {n, c} <- campuses, div(rem(n - 1, 20), 4) == k, do: c.id
        ensure_leader!(org, "1212557#{k}@c.us", person(k + 100, 2), ids)
      end

    length(leaders) + length(co) + length(sup)
  end

  defp ensure_leader!(org, chat_id, name, campus_ids) do
    leader =
      case LeaderIdentifier
           |> Ash.Query.filter(organization_id == ^org.id and kind == :chat and value == ^chat_id)
           |> Ash.Query.load(:leader)
           |> Ash.read_one!(authorize?: false) do
        nil ->
          Setup.request_leader!(
            %{organization_id: org.id, name: name, chat_ids: [chat_id], phones: []},
            authorize?: false
          )
          |> Setup.authorize_leader!(authorize?: false)

        identifier ->
          identifier.leader
      end

    Setup.edit_leader!(leader, %{campus_ids: campus_ids}, authorize?: false)
  end

  defp person(n, salt),
    do:
      "#{Enum.at(@first, :erlang.phash2({n, salt, :f}, 20))} #{Enum.at(@last, :erlang.phash2({n, salt, :l}, 20))}"

  defp leader_chat(n), do: "1212555#{pad(n)}@c.us"
  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(3, "0")

  # --- reports --------------------------------------------------------------------------------

  defp insert_report!(org, group, campus, date, k, text, message_id, review?) do
    chat = leader_chat(group.n)

    report =
      Report
      |> Ash.Changeset.for_create(:hold, %{
        organization_id: org.id,
        message_id: message_id,
        chat_id: chat,
        sender: String.replace_suffix(chat, "@c.us", ""),
        text: text,
        # The first report arrives after the meeting (about 22:00 local); a follow-up, the next day.
        received_at: received_at(date, k)
      })
      |> Ash.create!(authorize?: false)

    attrs =
      if review?,
        do: %{status: :needs_review, review: %{"reason" => "Demo: numbers are unclear"}},
        else: %{status: :posted, extraction: extraction(group, campus, date)}

    report |> Ash.Changeset.for_update(:update, attrs) |> Ash.update!(authorize?: false)
  end

  defp received_at(date, k) do
    local =
      DateTime.new!(
        Date.add(date, k),
        if(k == 0, do: ~T[22:00:00], else: ~T[12:30:00]),
        "America/New_York"
      )

    local |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second)
  end

  defp extraction(group, campus, date) do
    %{
      "source" => "demo",
      "is_report" => true,
      "groups" => [
        %{"group" => group.name, "campus_cm_id" => campus.cm_id, "date" => Date.to_iso8601(date)}
      ]
    }
  end

  defp records!(report, group, campus, categories, date, week, weeks) do
    for {key, category} <- categories,
        value = Curves.value(group, key, week, weeks),
        reduce: 0 do
      acc ->
        record =
          ReportRecord
          |> Ash.Changeset.for_create(:create, %{
            report_id: report.id,
            campus_cm_id: campus.cm_id,
            category_cm_id: category.cm_id,
            service_time_cm_id: campus.service_time_cm_id,
            date: date,
            value: value
          })
          |> Ash.create!(authorize?: false)

        record
        |> Ash.Changeset.for_update(:mark_posted, %{
          cm_record_id: 6_000_000 + :erlang.phash2({group.n, key, date}, 900_000)
        })
        |> Ash.update!(authorize?: false)

        acc + 1
    end
  end

  defp last_thursdays(today, weeks) do
    back = rem(Date.day_of_week(today) - 4 + 7, 7)
    back = if back == 0, do: 7, else: back
    last = Date.add(today, -back)
    for w <- (weeks - 1)..0//-1, do: Date.add(last, -7 * w)
  end
end
