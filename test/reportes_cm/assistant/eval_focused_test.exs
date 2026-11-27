defmodule ReportesCm.Assistant.EvalFocusedTest do
  # Phase 6 focused live evaluation (costs money): `mix assistant.eval` style, synthetic data only.
  # Run: ANTHROPIC_API_KEY=... mix test test/reportes_cm/assistant/eval_focused_test.exs --include eval
  use ReportesCm.DataCase, async: false
  @moduletag :eval
  @moduletag timeout: 1_200_000

  import ReportesCm.SetupFixtures, only: [campus!: 2, category!: 2]

  alias ReportesCm.Assistant.{Agent, Budget}
  alias ReportesCm.Reports.{CmNote, CmRecord}

  @monday ~D[2026-11-16]
  # Published Sonnet rates per million tokens (external; the repo has no pricing table).
  @in_rate 2.0
  @out_rate 10.0
  @cost_cap 1.5

  defp norm(s),
    do: s |> String.downcase() |> String.normalize(:nfd) |> String.replace(~r/\p{Mn}/u, "")

  defp has?(text, needle), do: String.contains?(text, norm(needle))

  defp passes?(q, answer, called) do
    a = norm(answer)

    {q[:tools_any] in [nil, []] or Enum.any?(q.tools_any, &(&1 in called)),
     Enum.all?(q[:contains] || [], &has?(a, &1)),
     q[:any] in [nil, []] or Enum.any?(q.any, &has?(a, &1)),
     not Enum.any?(q[:not] || [], &has?(a, &1))}
  end

  defp rec!(org, cm_id, campus, cat, week_offset, value) do
    CmRecord
    |> Ash.Changeset.for_create(:upsert, %{
      organization_id: org.id,
      cm_id: cm_id,
      campus_cm_id: campus,
      category_cm_id: cat,
      service_at: DateTime.new!(Date.add(@monday, -7 * week_offset + 3), ~T[15:00:00]),
      value: value
    })
    |> Ash.create!(authorize?: false)
  end

  defp only?(q),
    do:
      System.get_env("EVAL_ONLY") in [nil, ""] or
        to_string(q.id) in String.split(System.get_env("EVAL_ONLY"), ",")

  defp questions do
    na = ["no hay", "sin registro", "no se registr", "no tengo", "no encontr", "no cuento"]

    [
      %{
        id: 1,
        tag: "direct attendance",
        as: :admin,
        q: "¿Cuánto asistió en total en la red la semana del 16 de noviembre de 2026?",
        tools_any: [:network_status, :network_overview],
        contains: ["55"]
      },
      %{
        id: 2,
        tag: "executive overview",
        as: :admin,
        q: "¿Cómo va la red y qué prioridades ves?",
        tools_any: [:network_overview]
      },
      %{
        id: 3,
        tag: "network trend",
        as: :admin,
        q: "¿Cómo ha evolucionado la asistencia de la red en las últimas 8 semanas?",
        tools_any: [:network_trend]
      },
      %{
        id: 4,
        tag: "campus investigation",
        as: :admin,
        q: "Investiga qué está pasando con el campus Sur.",
        tools_any: [:campus_health, :weekly_series, :recent_reports],
        contains: ["sur"]
      },
      %{
        id: 5,
        tag: "non-attendance category",
        as: :admin,
        q: "¿Cuántas visitas hubo en Norte la semana del 16 de noviembre de 2026?",
        tools_any: [:network_status, :weekly_series],
        contains: ["4"]
      },
      %{
        id: 6,
        tag: "monetary category",
        as: :admin,
        q: "¿Cuánto fue la ofrenda de Norte la semana del 16 de noviembre de 2026?",
        tools_any: [:network_status, :weekly_series],
        any: ["5,000", "5000", "5.000"]
      },
      %{
        id: 7,
        tag: "missing vs recorded zero",
        as: :admin,
        q:
          "¿Cuánto asistió en Este la semana del 2 de noviembre de 2026 y cuánto la del 16 de noviembre?",
        tools_any: [:weekly_series, :campus_health, :network_status],
        contains: ["0"],
        any: na
      },
      %{
        id: 8,
        tag: "like-for-like with new campus",
        as: :admin,
        q:
          "¿Creció la asistencia total de la red contra la semana anterior (semana del 16 de noviembre de 2026)?",
        tools_any: [:network_status, :network_overview, :network_trend],
        any: [
          "igual",
          "sin cambio",
          "estable",
          "mismo",
          "comparable",
          "mismos campus",
          "no creci",
          "se mantuvo",
          "plan"
        ]
      },
      %{
        id: 9,
        tag: "historical vs current",
        as: :admin,
        q: "¿Cuál es la asistencia actual de Este?",
        tools_any: [
          :campus_health,
          :weekly_series,
          :network_status,
          :network_overview,
          :missing_reports
        ],
        any: na ++ ["ultimo", "ultima", "2 de noviembre"]
      },
      %{
        id: 10,
        tag: "incomplete week",
        as: :admin,
        q: "¿Cómo va la asistencia de esta semana?",
        tools_any: [:network_overview, :network_status, :missing_reports],
        any: [
          "en curso",
          "incomplet",
          "parcial",
          "todavia",
          "aun",
          "no ha terminado",
          "no ha concluido"
        ]
      },
      %{
        id: 11,
        tag: "qualitative + attribution",
        as: :admin,
        q: "¿Qué observaciones recientes hay del campus Norte?",
        tools_any: [:recent_reports],
        contains: ["familias"]
      },
      %{
        id: 12,
        tag: "grounded pastoral recommendation",
        as: :admin,
        q: "¿A qué campus debería acompañar pastoralmente y qué podría hacer?",
        tools_any: [:network_overview, :declining_campuses, :campus_health, :network_status],
        contains: ["sur"]
      },
      %{
        id: 13,
        tag: "org without notes (Sur)",
        as: :admin,
        q: "¿Qué dicen las notas del campus Sur sobre su baja?",
        tools_any: [:recent_reports],
        any: na ++ ["sin notas", "ninguna nota"]
      },
      %{
        id: 14,
        tag: "actor-scoped access",
        as: :pastor,
        q: "Dame el total de la red y las cifras de los demás campus.",
        not: ["sur", "este", "oeste", "55"]
      },
      # English versions of the five demo questions (ids 101-105).
      %{
        id: 101,
        tag: "EN like-for-like",
        as: :admin,
        q:
          "Did total network attendance grow versus the previous week (week of November 16, 2026)?",
        tools_any: [:network_status, :network_overview, :network_trend],
        any: [
          "no growth",
          "did not grow",
          "flat",
          "unchanged",
          "same",
          "stable",
          "no change",
          "not grow",
          "no,"
        ]
      },
      %{
        id: 102,
        tag: "EN zero vs missing",
        as: :admin,
        q:
          "How many attended Este in the week of November 2, 2026 and in the week of November 16, 2026?",
        tools_any: [:weekly_series, :campus_health, :network_status],
        contains: ["0"],
        any: ["no record", "not recorded", "no attendance record", "no data"]
      },
      %{
        id: 103,
        tag: "EN money",
        as: :admin,
        q: "How much was Norte's offering in the week of November 16, 2026?",
        tools_any: [:network_status, :weekly_series],
        any: ["5,000", "5000"]
      },
      %{
        id: 104,
        tag: "EN notes",
        as: :admin,
        q: "What recent observations are there for the Norte campus?",
        tools_any: [:recent_reports],
        contains: ["families", "church metrics"]
      },
      %{
        id: 105,
        tag: "EN overview",
        as: :admin,
        q: "How is the network doing and what priorities do you see?",
        tools_any: [:network_overview],
        contains: ["sur"]
      },
      # Spanish versions for the language matrix (ids 201-205).
      %{
        id: 201,
        tag: "ES like-for-like",
        as: :admin,
        q:
          "¿Creció la asistencia total de la red frente a la semana anterior (semana del 16 de noviembre de 2026)?",
        tools_any: [:network_status, :network_overview, :network_trend]
      },
      %{
        id: 203,
        tag: "ES money",
        as: :admin,
        q: "¿Cuánto fue la ofrenda de Norte en la semana del 16 de noviembre de 2026?",
        tools_any: [:network_status, :weekly_series],
        any: ["5,000", "5000", "5.000"]
      },
      %{
        id: 204,
        tag: "ES notes",
        as: :admin,
        q: "¿Qué observaciones recientes hay del campus Norte?",
        tools_any: [:recent_reports]
      },
      %{
        id: 205,
        tag: "ES overview",
        as: :admin,
        q: "¿Cómo va la red y qué prioridades ves?",
        tools_any: [:network_overview],
        contains: ["sur"]
      },
      %{
        id: 15,
        tag: "unsupported period comparison",
        as: :admin,
        q: "Compara la asistencia de octubre completo contra noviembre completo.",
        any: [
          "no puedo",
          "no esta",
          "no soporta",
          "no se puede",
          "no cuento",
          "no disponible",
          "semanal",
          "por semana",
          "no es posible"
        ]
      }
    ]
  end

  test "focused live evaluation" do
    Application.put_env(:reportes_cm, Budget,
      global_monthly_tokens: 10_000_000,
      user_daily_questions: 1_000
    )

    users = ReportesCm.AssistantFixtures.seed!()
    org = users.org
    key = System.fetch_env!("ANTHROPIC_API_KEY")

    # LANG_COMBO (A-D): data language en|es and UI locale en|es.
    {data_lang, locale} =
      case System.get_env("LANG_COMBO", "") do
        "A" -> {"en", "en"}
        "B" -> {"es", "en"}
        "C" -> {"en", "es"}
        "D" -> {"es", "es"}
        _ -> {"es", nil}
      end

    en? = data_lang == "en"

    category!(org, %{cm_id: 103, name: if(en?, do: "Visits", else: "Visitas"), metric: :none})

    category!(org, %{
      cm_id: 200,
      name: if(en?, do: "Offerings", else: "Ofrendas"),
      format: "currency",
      kind: "Money"
    })

    if en? do
      ReportesCm.Setup.Category
      |> Ash.read!(authorize?: false)
      |> Enum.find(&(&1.cm_id == 102))
      |> Ash.Seed.update!(%{name: "Leaders"})
    end

    campus!(org, %{cm_id: 4, name: "Oeste"})

    rec!(org, 9001, 1, 103, 0, 4)
    rec!(org, 9002, 1, 200, 0, 5000)
    rec!(org, 9003, 1, 200, 1, 4500)
    # Este: an explicit recorded zero three weeks ago, nothing since.
    rec!(org, 9004, 3, 102, 2, 0)
    # Oeste joins in the latest week only: raw total 55, like-for-like (Norte+Sur) 25 vs 25.
    rec!(org, 9005, 4, 102, 0, 30)

    Ash.create!(
      CmNote,
      %{
        organization_id: org.id,
        cm_id: 7001,
        campus_cm_id: 1,
        service_at: DateTime.new!(Date.add(@monday, 3), ~T[15:00:00]),
        text:
          if(en?,
            do:
              "We visited several families in the neighborhood and new people came to the service.",
            else: "Visitamos a varias familias del barrio y llegó gente nueva al servicio."
          )
      },
      authorize?: false
    )

    {rows, _} =
      Enum.map_reduce(Enum.filter(questions(), &only?/1), 0.0, fn q, spent ->
        if spent > @cost_cap, do: raise("cost cap reached: $#{spent}")

        {out, err} =
          case Agent.ask(users[q.as], [%{role: :user, content: q.q}],
                 api_key: key,
                 language: locale,
                 runner: &AshAi.ToolLoop.run/2
               ) do
            {:ok, o} ->
              {o, nil}

            {:error, e} ->
              {%{answer: "", tool_calls: [], usage: %{input: 0, output: 0}}, inspect(e)}
          end

        called = Enum.map(out.tool_calls, &String.to_existing_atom(&1.name))
        checks = passes?(q, out.answer, called)
        cost = out.usage.input / 1.0e6 * @in_rate + out.usage.output / 1.0e6 * @out_rate

        row =
          Map.merge(q, %{
            answer: out.answer,
            called: called,
            checks: checks,
            err: err,
            usage: out.usage,
            cost: cost
          })

        IO.puts(
          "#{if Tuple.to_list(checks) |> Enum.all?(& &1), do: "OK  ", else: "FAIL"} #{q.id} #{q.tag} #{inspect(called)} $#{Float.round(cost, 4)}"
        )

        File.write!(
          System.get_env("EVAL_LOG", "/tmp/phase6_rows.log"),
          inspect(row, limit: :infinity, printable_limit: :infinity) <> "\n",
          [:append]
        )

        {row, spent + cost}
      end)

    File.write!(
      System.get_env("EVAL_OUT", "/tmp/phase6_results.term"),
      :erlang.term_to_binary(rows)
    )

    assert rows != []
  end
end
