defmodule ReportesCm.Reports.Resolver do
  @moduledoc """
  El modelo propone, el código decide: de la extracción de Claude (conteos por rol)
  a valores por categoría de Church Metrics. Puro: sin base de datos ni red.
  """

  alias ReportesCm.Reports.Mapping

  @max_days_back 14

  @type result :: {:ok, map()} | {:needs_review, map()}

  # `default_campus`: el campus del líder. Se usa si el mensaje no nombra grupo; si lo
  # nombra y es otro campus, el reporte va a revisión (`:other_campus`).
  @spec resolve(map(), %Mapping{}, DateTime.t(), map() | nil) :: :ignore | [result()]
  def resolve(extraction, mapping, at, default_campus \\ nil)

  def resolve(
        %{"is_report" => true, "groups" => [_ | _] = groups} = extraction,
        mapping,
        at,
        default_campus
      ) do
    correction? = extraction["is_correction"] == true
    Enum.map(groups, &resolve_group(&1, correction?, mapping, at, default_campus))
  end

  def resolve(_extraction, _mapping, _at, _default_campus), do: :ignore

  defp resolve_group(group, correction?, mapping, received_at, default_campus) do
    campus = find_campus(group["group"], mapping, default_campus)
    {date, date_ok?} = resolve_date(group["date"], mapping.timezone, received_at)
    {counts, unknown} = split_roles(group, mapping)

    by_category =
      Enum.reduce(counts, %{}, fn {cat, n}, acc -> Map.update(acc, cat, n, &(&1 + n)) end)

    unknown_count = unknown |> Enum.map(& &1.count) |> Enum.sum()
    sum = by_category |> Map.values() |> Enum.sum() |> Kernel.+(unknown_count)
    total = group["total"]

    reasons =
      [
        if(is_nil(campus), do: :unknown_group),
        if(other_campus?(campus, default_campus), do: :other_campus),
        if(not date_ok?, do: :invalid_date),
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
         correction?: correction?
       }}
    else
      {:needs_review,
       %{
         reasons: reasons,
         group: group["group"],
         campus: campus,
         own_campus: default_campus,
         sum: sum,
         total: total,
         unknown_roles: Enum.map(unknown, & &1.label)
       }}
    end
  end

  defp other_campus?(nil, _default), do: false
  defp other_campus?(_campus, nil), do: false
  defp other_campus?(campus, default), do: campus.cm_id != default.cm_id

  defp total_reason(nil, _sum), do: nil
  defp total_reason(total, sum) when total != sum, do: :total_mismatch
  defp total_reason(_total, _sum), do: nil

  # Lo no mencionado es 0. Una corrección solo toca lo que menciona.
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

  defp find_campus(written, mapping, default) do
    if is_nil(written) or String.trim(written) == "" do
      default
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

  @doc "Todos los nombres con que se reconoce un rol (clave, etiqueta y sinónimos), normalizados."
  def role_names(role),
    do: Enum.map([role.key, role.label | role.synonyms], &normalize/1)

  @doc "Minúsculas, sin acentos, sin espacios ni puntuación."
  def normalize(text) do
    text
    |> String.downcase()
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/[^a-z0-9]/, "")
  end
end
