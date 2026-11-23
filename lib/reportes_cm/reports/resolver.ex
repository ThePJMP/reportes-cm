defmodule ReportesCm.Reports.Resolver do
  @moduledoc """
  El modelo propone, el código decide: de la extracción de Claude (conteos por rol)
  a valores por categoría de Church Metrics. Puro: sin base de datos ni red.
  """

  alias ReportesCm.Reports.Mapping

  @max_days_back 14

  @type result :: {:ok, map()} | {:needs_review, map()}

  @spec resolve(map(), %Mapping{}, DateTime.t()) :: :ignore | [result()]
  def resolve(%{"is_report" => true, "groups" => [_ | _] = groups} = extraction, mapping, at) do
    correction? = extraction["is_correction"] == true
    Enum.map(groups, &resolve_group(&1, correction?, mapping, at))
  end

  def resolve(_extraction, _mapping, _at), do: :ignore

  defp resolve_group(group, correction?, mapping, received_at) do
    campus = find_campus(group["group"], mapping)
    {date, date_ok?} = resolve_date(group["date"], mapping.timezone, received_at)
    {counts, unknown} = split_roles(group, mapping)

    by_category =
      Enum.reduce(counts, %{}, fn {cat, n}, acc -> Map.update(acc, cat, n, &(&1 + n)) end)

    unknown_count = unknown |> Enum.map(& &1.count) |> Enum.sum()
    sum = by_category |> Map.values() |> Enum.sum() |> Kernel.+(unknown_count)
    total = group["total"]
    missing = missing_categories(mapping, by_category)

    reasons =
      [
        if(is_nil(campus), do: :unknown_group),
        if(not date_ok?, do: :invalid_date),
        if(unknown != [], do: :unknown_role),
        total_reason(total, sum, missing, correction?, unknown)
      ]
      |> Enum.reject(&is_nil/1)

    if reasons == [] do
      {:ok,
       %{
         campus: campus,
         date: date,
         values: values(mapping, by_category, total, correction?),
         total: total,
         correction?: correction?
       }}
    else
      {:needs_review,
       %{
         reasons: reasons,
         group: group["group"],
         campus: campus,
         sum: sum,
         total: total,
         missing: if(:missing_categories in reasons, do: missing, else: []),
         unknown_roles: Enum.map(unknown, & &1.label)
       }}
    end
  end

  defp total_reason(nil, _sum, missing, correction?, unknown) do
    if missing != [] and not correction? and unknown == [], do: :missing_categories
  end

  defp total_reason(total, sum, _missing, _correction?, _unknown) when total != sum,
    do: :total_mismatch

  defp total_reason(_total, _sum, _missing, _correction?, _unknown), do: nil

  # Con total que cuadra, lo no mencionado es 0. Una corrección solo toca lo que menciona.
  defp values(mapping, by_category, total, correction?) do
    if is_nil(total) or correction? do
      by_category
    else
      Map.merge(Map.new(mapping.categories, &{&1.cm_id, 0}), by_category)
    end
  end

  defp missing_categories(mapping, by_category),
    do: for(c <- mapping.categories, not is_map_key(by_category, c.cm_id), do: c.name)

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
        name <- [role.key, role.label | role.synonyms],
        into: %{},
        do: {normalize(name), role}
  end

  defp find_campus(nil, _mapping), do: nil

  defp find_campus(written, mapping) do
    wanted = normalize(written)

    Enum.find(mapping.campuses, fn c ->
      Enum.any?([c.name | c.aliases], &(normalize(&1) == wanted))
    end)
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

  @doc "Minúsculas, sin acentos, sin espacios ni puntuación."
  def normalize(text) do
    text
    |> String.downcase()
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/[^a-z0-9]/, "")
  end
end
