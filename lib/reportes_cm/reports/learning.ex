defmodule ReportesCm.Reports.Learning do
  @moduledoc """
  Bucle de aprendizaje: cuando Claude lee un reporte que el parser no pudo, anota con
  qué texto escribió el líder cada rol (`role_labels`). Si ese texto no es todavía un
  nombre ni sinónimo del rol, queda como sugerencia para que el admin la apruebe.
  Nada se aprende solo: sin aprobación el parser no cambia.
  """

  require Ash.Query

  alias ReportesCm.Reports.Resolver
  alias ReportesCm.Setup.SynonymSuggestion

  @max_length 40

  @doc "Registra las sugerencias de una extracción de Claude. Devuelve cuántas texto distintos tocó."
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

  defp record(org, {key, text}) do
    existing =
      SynonymSuggestion
      |> Ash.Query.filter(organization_id == ^org.id and role_key == ^key and text == ^text)
      |> Ash.read_one!(authorize?: false)

    case existing do
      nil ->
        Ash.create!(SynonymSuggestion, %{organization_id: org.id, role_key: key, text: text},
          authorize?: false
        )

      suggestion ->
        Ash.update!(suggestion, %{}, action: :seen_again, authorize?: false)
    end
  end

  defp known(mapping) do
    names =
      for role <- mapping.roles,
          name <- [role.key, role.label | role.synonyms],
          into: MapSet.new(),
          do: Resolver.normalize(name)

    %{names: names, keys: Map.new(mapping.roles, &{&1.key, true})}
  end
end
