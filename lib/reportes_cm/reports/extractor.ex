defmodule ReportesCm.Reports.Extractor do
  @moduledoc """
  Claude turns a report's free text into counts **per role**, with forced
  tool use and a schema built from the organization's mapping. The model proposes;
  `Resolver` decides. Only the report text and the mapping names are sent to Claude.
  """

  alias ReportesCm.AI.Anthropic
  alias ReportesCm.Reports.Resolver

  @tool "record_report"
  @tags ~w(visita oracion crisis asistencia_atipica)

  @doc "→ `{:ok, extraction, %{input_tokens, output_tokens}}` | `{:error, reason}`."
  def extract(text, mapping, opts \\ []) do
    params = %{
      max_tokens: 1024,
      # The large mapping is cached (along with the tools): later calls pay much less for it.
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
        &{&1.key, Map.put(count, :description, "How many people with the role «#{&1.label}»")}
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
                  "Group name exactly as the leader wrote it; null if not written (do not guess)."
              },
              date: %{
                type: ["string", "null"],
                description: "YYYY-MM-DD solo si el mensaje dice la fecha; si no, null."
              },
              roles: %{type: "object", properties: roles, additionalProperties: false},
              unknown_roles: %{
                type: "array",
                description: "Roles with people that match none in the list.",
                items: %{
                  type: "object",
                  required: ["label", "count"],
                  properties: %{label: %{type: "string"}, count: count}
                }
              },
              role_labels: %{
                type: "array",
                description:
                  "For each role in `roles`, the exact text the leader used (typos included).",
                items: %{
                  type: "object",
                  required: ["written", "role"],
                  properties: %{written: %{type: "string"}, role: %{type: "string"}}
                }
              },
              notes: %{
                type: ["string", "null"],
                description:
                  "What the leader reports besides the numbers (visitors, prayer, situations), in their own words. No greetings, signatures or attendance figures; null if none."
              },
              tags: %{
                type: "array",
                description: "Tags for `notes`; empty if there is no note.",
                items: %{type: "string", enum: @tags}
              },
              total: %{
                type: ["integer", "null"],
                description: "The «Total» the leader wrote; null if absent."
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
    You read the weekly reports that cell leaders send over WhatsApp \
    and call the #{@tool} tool with the numbers.

    Roles (always use the key on the left; after it come the names and synonyms leaders write):
    #{roles}

    Known groups (put in `group` the name exactly as it appears in the message):
    #{groups}

    Rules:
    - Return numbers only. Ignore people's names, including those in parentheses.
    - Animals, emojis and anything that is not a person are not counted.
    - Fix obvious typos («liderer», «invitandos»).
    - If a person has a role that is not in the list, put it in unknown_roles; do not put it in another role.
    - In `role_labels`, for each role you filled, put the text exactly as the leader wrote it.
    - Copy the message's «Total» into `total` without recalculating it. If there is no total, null.
    - Do not invent: if a role is not mentioned, leave it out. If the message is not a report, is_report=false.
    - If the message corrects a previous report, is_correction=true and include only what it corrects.
    - What is not a figure (visitors, requests, situations) goes in `notes` in the leader's words, without people's proper names; put the applicable ones in `tags`.
    - If the message has several groups, one element per group.
    """
  end

  # The schema is not enough (the model can drift): validate in code.
  defp validate(%{"is_report" => is_report, "groups" => groups} = input, mapping)
       when is_boolean(is_report) and is_list(groups) do
    # Accepts the category key or any name the mapping recognizes (old reports).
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
