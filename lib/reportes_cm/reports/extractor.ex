defmodule ReportesCm.Reports.Extractor do
  @moduledoc """
  Claude convierte el texto libre de un reporte en conteos **por rol**, con tool use
  forzado y un esquema armado desde el mapeo de la organización. El modelo propone;
  `Resolver` decide. A Claude solo viaja el texto del reporte y los nombres del mapeo.
  """

  alias ReportesCm.AI.Anthropic
  alias ReportesCm.Reports.Resolver

  @tool "record_report"
  @tags ~w(visita oracion crisis asistencia_atipica)

  @doc "→ `{:ok, extraction, %{input_tokens, output_tokens}}` | `{:error, reason}`."
  def extract(text, mapping, opts \\ []) do
    params = %{
      max_tokens: 1024,
      # El mapeo grande se cachea (junto con las herramientas): las siguientes llamadas lo pagan mucho más barato.
      system: [%{type: "text", text: system_prompt(mapping), cache_control: %{type: "ephemeral"}}],
      tools: [
        %{name: @tool, description: "Registra el reporte semanal.", input_schema: schema(mapping)}
      ],
      tool_choice: %{type: "tool", name: @tool},
      messages: [%{role: "user", content: text}]
    }

    with {:ok, body} <- Anthropic.messages(params, opts),
         {:ok, input} <- tool_input(body),
         :ok <- validate(input, mapping) do
      usage = body["usage"] || %{}
      {:ok, input, %{input_tokens: usage["input_tokens"], output_tokens: usage["output_tokens"]}}
    end
  end

  defp tool_input(%{"content" => content}) do
    case Enum.find(content, &(&1["type"] == "tool_use" and &1["name"] == @tool)) do
      %{"input" => input} when is_map(input) -> {:ok, input}
      _ -> {:error, :no_tool_use}
    end
  end

  defp tool_input(_), do: {:error, :no_tool_use}

  defp schema(mapping) do
    count = %{type: "integer", minimum: 0}

    roles =
      mapping.roles
      |> Map.new(
        &{&1.key, Map.put(count, :description, "Cuántas personas con el rol «#{&1.label}»")}
      )

    %{
      type: "object",
      required: ["is_report", "groups"],
      properties: %{
        is_report: %{
          type: "boolean",
          description: "false si el mensaje no es un reporte (saludos, avisos)."
        },
        is_correction: %{
          type: "boolean",
          description: "true si corrige un reporte anterior y solo da lo que cambia."
        },
        groups: %{
          type: "array",
          items: %{
            type: "object",
            required: ["group", "date", "roles", "unknown_roles", "total"],
            properties: %{
              group: %{
                type: ["string", "null"],
                description:
                  "Nombre del grupo tal como lo escribió el líder; null si no lo escribió (no lo adivines)."
              },
              date: %{
                type: ["string", "null"],
                description: "YYYY-MM-DD solo si el mensaje dice la fecha; si no, null."
              },
              roles: %{type: "object", properties: roles, additionalProperties: false},
              unknown_roles: %{
                type: "array",
                description: "Roles con personas que no corresponden a ninguno de la lista.",
                items: %{
                  type: "object",
                  required: ["label", "count"],
                  properties: %{label: %{type: "string"}, count: count}
                }
              },
              role_labels: %{
                type: "array",
                description:
                  "Por cada rol de `roles`, el texto exacto con que lo escribió el líder (con sus errores).",
                items: %{
                  type: "object",
                  required: ["written", "role"],
                  properties: %{written: %{type: "string"}, role: %{type: "string"}}
                }
              },
              notes: %{
                type: ["string", "null"],
                description:
                  "Lo que el líder cuenta además de las cifras (visitas, oración, situaciones), con sus palabras. Sin saludos, firmas ni cifras de asistencia; null si no hay."
              },
              tags: %{
                type: "array",
                description: "Etiquetas de `notes`; vacío si no hay nota.",
                items: %{type: "string", enum: @tags}
              },
              total: %{
                type: ["integer", "null"],
                description: "El «Total» que escribió el líder; null si no lo puso."
              }
            }
          }
        }
      }
    }
  end

  defp system_prompt(mapping) do
    roles =
      Enum.map_join(mapping.roles, "\n", fn r ->
        "- #{r.key}: #{Enum.join([r.label | r.synonyms], ", ")}"
      end)

    groups =
      Enum.map_join(mapping.campuses, "\n", fn c ->
        "- #{Enum.join([c.name | c.aliases], ", ")}"
      end)

    """
    Eres el asistente que lee los reportes semanales que los líderes de célula mandan por WhatsApp \
    y llama a la herramienta #{@tool} con los números.

    Roles (usa siempre la clave a la izquierda; después van los nombres y sinónimos con que los escriben):
    #{roles}

    Grupos conocidos (escribe en `group` el nombre tal como viene en el mensaje):
    #{groups}

    Reglas:
    - Devuelve solo números. Ignora los nombres de personas, también los que van entre paréntesis.
    - Los animales, emojis y cosas que no son personas no se cuentan.
    - Corrige errores de dedo evidentes («liderer», «invitandos»).
    - Si una persona tiene un rol que no está en la lista, ponla en unknown_roles; no la metas en otro rol.
    - En `role_labels` pon, por cada rol que llenaste, el texto tal como lo escribió el líder.
    - Copia el «Total» del mensaje en `total` sin recalcularlo. Si no hay total, null.
    - No inventes: si un rol no se menciona, no lo pongas. Si el mensaje no es un reporte, is_report=false.
    - Si el mensaje corrige un reporte anterior, is_correction=true y solo incluye lo que corrige.
    - Lo que no son cifras (visitas, peticiones, situaciones) va en `notes` con las palabras del líder, sin nombres propios de personas; pon en `tags` las que apliquen.
    - Si el mensaje trae varios grupos, un elemento por grupo.
    """
  end

  # El esquema no basta (el modelo puede desviarse): se valida en código.
  defp validate(%{"is_report" => is_report, "groups" => groups} = input, mapping)
       when is_boolean(is_report) and is_list(groups) do
    # Vale la clave de la categoría o cualquier nombre que el mapeo reconozca (reportes viejos).
    keys =
      MapSet.new(for(r <- mapping.roles, n <- Resolver.role_names(r), do: n))

    if Enum.all?(groups, &valid_group?(&1, keys)) and
         (is_nil(input["is_correction"]) or is_boolean(input["is_correction"])),
       do: :ok,
       else: {:error, :invalid_output}
  end

  defp validate(_, _), do: {:error, :invalid_output}

  defp valid_group?(%{"group" => group, "roles" => roles} = g, keys)
       when (is_binary(group) or is_nil(group)) and is_map(roles) do
    Enum.all?(roles, fn {k, n} -> MapSet.member?(keys, Resolver.normalize(k)) and count?(n) end) and
      valid_date?(g["date"]) and
      (is_nil(g["total"]) or count?(g["total"])) and
      (is_nil(g["notes"]) or is_binary(g["notes"])) and
      Enum.all?(g["tags"] || [], &(&1 in @tags)) and
      Enum.all?(g["unknown_roles"] || [], &valid_unknown?/1)
  end

  defp valid_group?(_, _), do: false

  defp valid_unknown?(%{"label" => label, "count" => n}), do: is_binary(label) and count?(n)
  defp valid_unknown?(_), do: false

  defp count?(n), do: is_integer(n) and n >= 0

  defp valid_date?(nil), do: true
  defp valid_date?(d) when is_binary(d), do: match?({:ok, _}, Date.from_iso8601(d))
  defp valid_date?(_), do: false
end
