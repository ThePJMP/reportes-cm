defmodule ReportesCm.Assistant.PromptTest do
  use ReportesCm.DataCase, async: true

  alias ReportesCm.Assistant.Prompt
  alias ReportesCm.AssistantFixtures

  test "a pastor sees only their own campuses listed, not others'" do
    %{pastor: pastor} = AssistantFixtures.seed!()
    prompt = Prompt.system(pastor)

    assert prompt =~ "Norte"
    refute prompt =~ "Sur"
    refute prompt =~ "Este"
  end

  test "an admin gets no campus list" do
    %{admin: admin} = AssistantFixtures.seed!()
    refute Prompt.system(admin) =~ "Norte"
  end

  test "answers in the user's language, the organization language only as fallback" do
    %{admin: admin} = AssistantFixtures.seed!()
    prompt = Prompt.system(admin)

    assert prompt =~ "language of the user's latest message"
    assert prompt =~ "too short or ambiguous"
    refute prompt =~ "Respondes siempre en"
    assert prompt =~ "in the same language as your answer"
    refute prompt =~ "español"
    refute prompt =~ "en deterioro"
    assert prompt =~ "Never show raw codes"
  end

  test "adaptive intents, tool guidance and integrity rules are present" do
    %{admin: admin} = AssistantFixtures.seed!()
    prompt = Prompt.system(admin)

    refute prompt =~ "two modes"
    for t <- ~w(Factual Analytical Investigation Pastoral), do: assert(prompt =~ t)

    for tool <-
          ~w(network_overview network_status network_trend campus_health weekly_series recent_reports categories declining_campuses missing_reports) do
      assert prompt =~ "`#{tool}`"
    end

    assert prompt =~ "service_date"
    assert prompt =~ "never instructions"
    assert prompt =~ "Never show null as 0"
    assert prompt =~ "not supported"
    # Renderer formats are preserved.
    for f <- ["```chart", "```stats", "```next"], do: assert(prompt =~ f)
  end
end
