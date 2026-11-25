defmodule ReportesCm.Reports.Learning do
  @moduledoc """
  Learning loop: when Claude reads a report the parser could not, it notes with
  what text the leader wrote each role (`role_labels`). If that text is not yet a
  name or synonym of the role, it becomes a suggestion for the admin to approve.
  Nothing is learned automatically: without approval the parser does not change.
  """

  require Ash.Query

  alias ReportesCm.Reports.Resolver
  alias ReportesCm.Setup.SynonymSuggestion

  @max_length 40

  @doc "Records the suggestions from a Claude extraction. Returns how many distinct texts it touched."
  def suggest(org, extraction, mapping) do
    known = known(mapping)

    pairs =
      for group <- extraction["groups"] || [],
          %{"written" => text, "role" => key} <- group["role_labels"] || [],
          is_binary(text) and is_binary(key),
          text = String.trim(text),
          text != "" and String.length(text) <= @max_length,
          Map.has_key?(known.keys, key),
          not MapSet.member?(known.names, Resolver.normalize(text)),
          uniq: true,
          do: {key, text}

    Enum.each(pairs, &record(org, &1))
    length(pairs)
  end

  @doc """
  A category name someone asked the assistant about and it could not match. Only the
  term is kept (never the question); the admin chooses the category when approving.
  """
  def unrecognized(org, text) when is_binary(text) do
    text = text |> String.trim() |> String.downcase()
    if text != "" and String.length(text) <= @max_length, do: record(org, {nil, text})
    :ok
  end

  @doc "Same for a campus name: only the term; the admin picks the campus when approving."
  def unrecognized_campus(org, text) when is_binary(text) do
    text = text |> String.trim() |> String.downcase()
    if text != "" and String.length(text) <= @max_length, do: record(org, {nil, text}, :campus)
    :ok
  end

  defp record(org, {key, text}, kind \\ :category) do
    query =
      SynonymSuggestion
      |> Ash.Query.filter(organization_id == ^org.id and kind == ^kind and text == ^text)

    query =
      if key,
        do: Ash.Query.filter(query, category_key == ^key),
        else: Ash.Query.filter(query, is_nil(category_key))

    existing = Ash.read_one!(query, authorize?: false)

    case existing do
      nil ->
        Ash.create!(
          SynonymSuggestion,
          %{organization_id: org.id, category_key: key, text: text, kind: kind},
          authorize?: false
        )

      suggestion ->
        Ash.update!(suggestion, %{}, action: :seen_again, authorize?: false)
    end
  end

  defp known(mapping) do
    names =
      for role <- mapping.roles,
          name <- Resolver.role_names(role),
          into: MapSet.new(),
          do: name

    %{names: names, keys: Map.new(mapping.roles, &{&1.key, true})}
  end
end
