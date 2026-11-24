defmodule ReportesCm.Reports.Resolver do
  @moduledoc """
  The model proposes, the code decides: turns Claude's extraction (counts per role)
  into Church Metrics category values. Pure: no database or network.
  """

  alias ReportesCm.Reports.Mapping

  @max_days_back 14

  @type result :: {:ok, map()} | {:needs_review, map()}

  # `own_campuses`: the leader's campuses. If the message names no group, theirs is used
  # when they have just one (with several nothing is guessed: review). If it names a campus that
  # is not theirs, the report goes to review (`:other_campus`).
  # `prior`: `fn campus_cm_id -> Date | nil` with the date of the last published report; a
  # correction without a date is tied to it (no prior report → review `:no_prior_report`).
  @spec resolve(map(), %Mapping{}, DateTime.t(), [map()], (integer() -> Date.t() | nil)) ::
          :ignore | [result()]
  def resolve(extraction, mapping, at, own_campuses \\ [], prior \\ fn _ -> nil end)

  def resolve(
        %{"is_report" => true, "groups" => [_ | _] = groups} = extraction,
        mapping,
        at,
        own_campuses,
        prior
      ) do
    correction? = extraction["is_correction"] == true
    Enum.map(groups, &resolve_group(&1, correction?, mapping, at, own_campuses, prior))
  end

  def resolve(_extraction, _mapping, _at, _own_campuses, _prior), do: :ignore

  defp resolve_group(group, correction?, mapping, received_at, own_campuses, prior) do
    campus = find_campus(group["group"], mapping, own_campuses)
    {date, date_ok?} = resolve_date(group["date"], mapping.timezone, received_at)
    {date, no_prior?} = tie_to_prior(correction? and is_nil(group["date"]), campus, date, prior)
    {counts, unknown} = split_roles(group, mapping)

    by_category =
      Enum.reduce(counts, %{}, fn {cat, n}, acc -> Map.update(acc, cat, n, &(&1 + n)) end)

    unknown_count = unknown |> Enum.map(& &1.count) |> Enum.sum()
    sum = by_category |> Map.values() |> Enum.sum() |> Kernel.+(unknown_count)
    total = group["total"]

    reasons =
      [
        if(is_nil(campus), do: :unknown_group),
        if(other_campus?(campus, own_campuses), do: :other_campus),
        if(not date_ok?, do: :invalid_date),
        if(no_prior?, do: :no_prior_report),
        if(unknown != [], do: :unknown_role),
        total_reason(total, sum)
      ]
      |> Enum.reject(&is_nil/1)

    if reasons == [] do
      {:ok,
       %{
         campus: campus,
         date: date,
         values: values(mapping, by_category, correction?),
         total: total,
         correction?: correction?,
         notes: group["notes"]
       }}
    else
      {:needs_review,
       %{
         reasons: reasons,
         group: group["group"],
         campus: campus,
         own_campuses: own_campuses,
         sum: sum,
         total: total,
         unknown_roles: Enum.map(unknown, & &1.label)
       }}
    end
  end

  defp tie_to_prior(true, %{cm_id: cm_id}, date, prior),
    do: if(prior_date = prior.(cm_id), do: {prior_date, false}, else: {date, true})

  defp tie_to_prior(_, _campus, date, _prior), do: {date, false}

  defp other_campus?(nil, _own), do: false
  defp other_campus?(_campus, []), do: false
  defp other_campus?(campus, own), do: campus.cm_id not in Enum.map(own, & &1.cm_id)

  defp total_reason(nil, _sum), do: nil
  defp total_reason(total, sum) when total != sum, do: :total_mismatch
  defp total_reason(_total, _sum), do: nil

  # Anything not mentioned is 0. A correction only touches what it mentions.
  defp values(_mapping, by_category, true), do: by_category

  defp values(mapping, by_category, false),
    do: Map.merge(Map.new(mapping.categories, &{&1.cm_id, 0}), by_category)

  # → {[{category_cm_id, count}], [%{label, count}]}
  defp split_roles(group, mapping) do
    index = role_index(mapping)

    mapped_and_unknown =
      Enum.map(group["roles"] || %{}, fn {key, n} ->
        case Map.fetch(index, normalize(key)) do
          {:ok, role} -> {:ok, {role.category_cm_id, n}}
          :error -> {:unknown, %{label: key, count: n}}
        end
      end)

    declared_unknown =
      for %{"label" => label, "count" => n} <- group["unknown_roles"] || [],
          do: {:unknown, %{label: label, count: n}}

    all = mapped_and_unknown ++ declared_unknown
    {for({:ok, v} <- all, do: v), for({:unknown, v} <- all, do: v)}
  end

  defp role_index(mapping) do
    for role <- mapping.roles,
        name <- role_names(role),
        into: %{},
        do: {name, role}
  end

  defp find_campus(written, mapping, own) do
    if is_nil(written) or String.trim(written) == "" do
      with [only] <- own, do: only, else: (_ -> nil)
    else
      wanted = normalize(written)

      Enum.find(mapping.campuses, fn c ->
        Enum.any?([c.name | c.aliases], &(normalize(&1) == wanted))
      end)
    end
  end

  # → {date, ok?}
  defp resolve_date(date, timezone, received_at) do
    today = received_at |> DateTime.shift_zone!(timezone) |> DateTime.to_date()

    with iso when is_binary(iso) <- date,
         {:ok, parsed} <- Date.from_iso8601(iso) do
      ok? = Date.compare(parsed, today) != :gt and Date.diff(today, parsed) <= @max_days_back
      {parsed, ok?}
    else
      nil -> {today, true}
      _ -> {today, false}
    end
  end

  @doc "All names a role is recognized by (key, label and synonyms), normalized."
  def role_names(role),
    do: Enum.map([role.key, role.label | role.synonyms], &normalize/1)

  @doc "Lowercase, no accents, no spaces or punctuation."
  def normalize(text) do
    text
    |> String.downcase()
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/[^a-z0-9]/, "")
  end
end
