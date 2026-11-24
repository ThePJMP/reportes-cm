defmodule ReportesCm.Reports.Parser do
  @moduledoc """
  Reads without AI the reports that follow the template ("Reporte de asistencia CJ 518",
  "2 líderes", "Total 8"). Returns the same extraction as `Extractor`, so
  `Resolver` decides the same way. It is strict: if a single line is not recognized, a campus
  is ambiguous or a role repeats, it returns `:fallback` and the message goes to Claude.
  Lines without figures that are not part of the template are stored as `notes` (no AI).
  """

  alias ReportesCm.Reports.Resolver

  @header_words ~w(reporte reportes asistencia de del la el grupo celula campus semanal buenas noches
    dias tardes hola comparto)

  @doc "→ `{:ok, extraction}` | `:fallback`."
  def parse(text, mapping) when is_binary(text) do
    lines =
      text
      |> String.split("\n")
      |> Enum.map(&clean/1)
      |> Enum.reject(&(&1 == ""))

    index = role_index(mapping)
    classified = Enum.map(lines, &classify(&1, index, mapping))

    campuses = for {:campus, written, cm_id} <- classified, do: {written, cm_id}
    roles = for {:role, key, n} <- classified, do: {key, n}
    totals = for {:total, n} <- classified, do: n
    keys = Enum.map(roles, &elem(&1, 0))

    # A line without figures that is not part of the template is a note; with figures it could be a misspelled role.
    unknown = for {:unknown, line} <- classified, do: line
    notes = Enum.reject(unknown, &countable?/1)

    if unknown != notes or roles == [] or length(campuses) > 1 or
         length(totals) > 1 or keys != Enum.uniq(keys) do
      :fallback
    else
      {:ok,
       %{
         "source" => "parser",
         "is_report" => true,
         "is_correction" => false,
         "groups" => [
           %{
             "group" => with([{written, _}] <- campuses, do: written, else: (_ -> nil)),
             "date" => nil,
             "roles" => Map.new(roles),
             "unknown_roles" => [],
             "total" => List.first(totals),
             "notes" => if(notes != [], do: Enum.join(notes, "\n"))
           }
         ]
       }}
    end
  end

  # Figures, spelled-out numbers or corrections: that is not a note, Claude reads it.
  @counting ~w(un una uno dos tres cuatro cinco seis siete ocho nueve diez once doce
    correccion corrijo corregir)

  defp countable?(line),
    do:
      line =~ ~r/\d/ or
        Enum.any?(String.split(line), &(Resolver.normalize(&1) in @counting))

  # No parentheses (names, clarifications) nor bullets or punctuation at the edges.
  defp clean(line) do
    line
    |> String.replace(~r/\([^)]*\)/u, "")
    |> String.replace(~r/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/u, "")
  end

  defp classify(line, index, mapping) do
    cond do
      match = role_line(line, index) ->
        match

      match = total_line(line) ->
        match

      campus = find_campus(line, mapping) ->
        campus

      greeting?(line) ->
        :ignore

      true ->
        {:unknown, line}
    end
  end

  # «Total 8 personas» o «11 en total».
  defp total_line(line) do
    case Regex.run(~r/^total\b\D*(\d+)\D*$|^(\d+)\s+en\s+total$/iu, line) do
      [_, n] -> {:total, String.to_integer(n)}
      [_, "", n] -> {:total, String.to_integer(n)}
      _ -> nil
    end
  end

  # "2 líderes" or "Líderes: 2".
  defp role_line(line, index) do
    case Regex.run(~r/^(\d+)\s+(\D+)$|^(\D+?)\s*[:\-=]\s*(\d+)$/u, line) do
      [_, n, name] -> role(index, name, n)
      [_, "", "", name, n] -> role(index, name, n)
      _ -> nil
    end
  end

  defp role(index, name, n) do
    case Map.fetch(index, Resolver.normalize(name)) do
      {:ok, key} -> {:role, key, String.to_integer(n)}
      :error -> nil
    end
  end

  # A campus if any sequence of 1 to 4 words in the line is its name or alias.
  defp find_campus(line, mapping) do
    words = String.split(line)

    found =
      for size <- 1..4,
          chunk <- Enum.chunk_every(words, size, 1, :discard),
          written = Enum.join(chunk, " "),
          wanted = Resolver.normalize(written),
          campus <- mapping.campuses,
          Enum.any?([campus.name | campus.aliases], &(Resolver.normalize(&1) == wanted)),
          do: {written, campus.cm_id}

    case Enum.uniq_by(found, &elem(&1, 1)) do
      [{written, cm_id}] -> if header?(words, written), do: {:campus, written, cm_id}
      _ -> nil
    end
  end

  # Saludos y encabezados sin campus: solo palabras de relleno.
  defp greeting?(line),
    do: Enum.all?(String.split(line), &(Resolver.normalize(&1) in @header_words))

  # The campus line may only carry header words besides the name.
  defp header?(words, written) do
    rest = words -- String.split(written)
    Enum.all?(rest, &(Resolver.normalize(&1) in @header_words))
  end

  defp role_index(mapping) do
    for role <- mapping.roles,
        name <- Resolver.role_names(role),
        into: %{},
        do: {name, role.key}
  end
end
