defmodule ReportesCm.Demo.Curves do
  @moduledoc """
  Weekly demo numbers per group, shaped by the group's `profile` (see `Demo.Zones`).
  Pure and deterministic (`:erlang.phash2`). `nil` means "no report that week":
  never zero, so the assistant can tell silence from an empty room.
  """

  @keys [:attendance, :kids, :guests, :salvations, :rededications, :contributions, :leaders]
  @names %{
    attendance: "Attendance",
    kids: "Attendance - Kids",
    guests: "First-Time Guests",
    salvations: "Salvations",
    rededications: "Rededications",
    contributions: "Contributions",
    leaders: "Emerging Leaders"
  }
  @spike_week 7

  def keys, do: @keys
  def category_name(key), do: Map.fetch!(@names, key)

  @doc "Value of `key` for `group` in `week` (0 = oldest of `weeks`), or `nil` if silent."
  def value(%{profile: profile} = group, key, week, weeks) when key in @keys do
    if silent?(profile, week, weeks), do: nil, else: compute(key, group, week, weeks)
  end

  defp silent?(:ghost, w, weeks), do: w >= weeks - 3
  defp silent?(:newborn, w, weeks), do: w < weeks - 5
  defp silent?(_, _, _), do: false

  defp compute(:attendance, g, w, weeks), do: attendance(g, w, weeks)

  defp compute(:kids, %{n: n} = g, w, weeks),
    do: round(attendance(g, w, weeks) * (0.2 + :erlang.phash2({n, :kids}, 16) / 100))

  defp compute(:guests, %{profile: p}, _, _) when p in [:declining, :closed], do: 0

  defp compute(:guests, %{profile: :growing, n: n}, w, _),
    do: 1 + if(w >= 5, do: 1, else: 0) + h(n, :guests, w, 2)

  defp compute(:guests, %{profile: :newborn, n: n}, w, _), do: h(n, :guests, w, 2)
  defp compute(:guests, %{n: n}, w, _), do: if(h(n, :guests, w, 4) == 0, do: 1, else: 0)

  defp compute(:salvations, %{profile: p}, _, _) when p in [:declining, :closed], do: 0

  defp compute(:salvations, %{profile: :spike, n: n}, @spike_week, _), do: 3 + h(n, :salv, 0, 3)

  defp compute(:salvations, %{profile: p, n: n}, w, _) do
    if h(n, :salv, w, if(p == :growing, do: 5, else: 10)) == 0, do: 1, else: 0
  end

  defp compute(:rededications, %{n: n}, w, _), do: if(h(n, :reded, w, 40) == 0, do: 1, else: 0)

  defp compute(:leaders, %{profile: :burnout}, _, _), do: 0
  defp compute(:leaders, %{profile: :strong}, _, _), do: 2

  defp compute(:leaders, %{profile: :growing}, w, _), do: if(w >= 8, do: 2, else: 1)

  defp compute(:leaders, %{n: n}, _, _), do: h(n, :lead, 0, 3)

  defp compute(:contributions, %{n: n, profile: p} = g, w, weeks) do
    if h(n, :zero, w, 28) == 0 do
      0
    else
      per_head = if p == :strong, do: 24 + h(n, :ph, 0, 4), else: 10 + h(n, :ph, 0, 16)
      round(attendance(g, w, weeks) * per_head / 5) * 5
    end
  end

  # Attendance of adults.
  defp attendance(%{profile: :growing, n: n}, w, _), do: 11 + round(w * 0.75) + noise(n, w)
  defp attendance(%{profile: :declining, n: n}, w, _) when w <= 9, do: 14 + noise(n, w)

  defp attendance(%{profile: :declining, n: n}, w, _),
    do: 14 - round(1.75 * (w - 9)) + noise(n, w)

  defp attendance(%{profile: :closed, n: n}, w, _), do: 12 + noise(n, w)
  defp attendance(%{profile: :burnout, n: n}, w, _), do: 22 + h(n, :att, w, 5) - 2
  defp attendance(%{profile: :strong, n: n}, w, _), do: 19 + h(n, :att, w, 5) - 2

  defp attendance(%{profile: :newborn, n: n}, w, weeks),
    do: 5 + (w - (weeks - 5)) + h(n, :att, w, 2)

  defp attendance(%{profile: :spike, n: n} = g, @spike_week, w),
    do: 3 * steady(g, @spike_week, w, n)

  defp attendance(%{n: n} = g, w, weeks), do: steady(g, w, weeks, n)

  defp steady(_g, w, _weeks, n), do: 10 + h(n, :base, 0, 4) + season(w) + noise(n, w)

  defp season(w) when w <= 1, do: -1
  defp season(w) when w in 3..5, do: 1
  defp season(_), do: 0

  defp noise(n, w), do: h(n, :att, w, 3) - 1
  defp h(n, tag, w, m), do: :erlang.phash2({n, tag, w}, m)
end
