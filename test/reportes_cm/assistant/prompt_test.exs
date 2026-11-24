defmodule ReportesCm.Assistant.PromptTest do
  use ReportesCm.DataCase, async: true

  alias ReportesCm.Assistant.Prompt
  alias ReportesCm.AssistantFixtures

  test "el pastor ve listados solo sus campus, sin los ajenos" do
    %{pastor: pastor} = AssistantFixtures.seed!()
    prompt = Prompt.system(pastor)

    assert prompt =~ "Norte"
    refute prompt =~ "Sur"
    refute prompt =~ "Este"
  end

  test "el admin no recibe lista de campus" do
    %{admin: admin} = AssistantFixtures.seed!()
    refute Prompt.system(admin) =~ "Norte"
  end
end
