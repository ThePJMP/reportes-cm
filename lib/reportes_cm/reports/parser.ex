defmodule ReportesCm.Reports.Parser do
  @moduledoc """
  Lee sin IA los reportes que siguen la plantilla («Reporte de asistencia CJ 518»,
  «2 líderes», «Total 8»). Devuelve la misma extracción que `Extractor`, para que
  `Resolver` decida igual. Es estricto: si una sola línea no se reconoce, un campus
  es ambiguo o un rol se repite, devuelve `:fallback` y el mensaje va a Claude.
  Las líneas sin cifras que no son de la plantilla se guardan como `notes` (sin IA).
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

    # Una línea sin cifras que no es de la plantilla es una nota; con cifras podría ser un rol mal escrito.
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

  # Cifras, números con letra o correcciones: eso no es una nota, lo lee Claude.
  @counting ~w(un una uno dos tres cuatro cinco seis siete ocho nueve diez once doce
    correccion corrijo corregir)

  defp countable?(line),
    do:
      line =~ ~r/\d/ or
        Enum.any?(String.split(line), &(Resolver.normalize(&1) in @counting))

  # Sin paréntesis (nombres, aclaraciones) ni viñetas o puntuación en los bordes.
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

  # «2 líderes» o «Líderes: 2».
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

  # Un campus si alguna secuencia de 1 a 4 palabras de la línea es su nombre o alias.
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

  # La línea del campus solo puede llevar palabras de encabezado además del nombre.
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
