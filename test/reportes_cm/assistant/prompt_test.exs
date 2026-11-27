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

  test "the response language is an explicit context value with an explicit-request override" do
    %{admin: admin} = AssistantFixtures.seed!()
    es = Prompt.system(admin, language: "es")
    en = Prompt.system(admin, language: "en")

    assert es =~ "interface language is Spanish"
    assert es =~ "Write the ENTIRE answer"
    assert es =~ "in Spanish, even when"
    assert es =~ "explicitly asks for another language"
    assert es =~ "Keep campus and category names exactly"
    assert en =~ "interface language is English"
    refute en =~ "Spanish"
    refute en =~ "language of the user's latest message"
    assert en =~ "in the same language as your answer"
    refute en =~ "español"
    assert en =~ "Never show raw codes"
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

  test "broad questions stay on network_overview and an empty default week is handled once" do
    %{admin: admin} = AssistantFixtures.seed!()
    prompt = Prompt.system(admin)

    assert prompt =~ "answered from `network_overview` alone"
    assert prompt =~ "Never call a tool twice with the same arguments"
    assert prompt =~ "`coverage.recorded` is 0"
  end
end
