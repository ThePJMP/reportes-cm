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

    assert prompt =~ "en el idioma en que te escribe el usuario"
    refute prompt =~ "Respondes siempre en"
    assert prompt =~ "en el mismo idioma de tu respuesta"
  end
end
