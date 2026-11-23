defmodule ReportesCm.AI.AnthropicModelTest do
  use ExUnit.Case, async: false

  alias ReportesCm.AI.Anthropic

  setup do
    previous = Application.get_env(:reportes_cm, Anthropic)
    on_exit(fn -> Application.put_env(:reportes_cm, Anthropic, previous) end)
    %{previous: previous}
  end

  defp put_model(previous, model),
    do: Application.put_env(:reportes_cm, Anthropic, Keyword.put(previous, :model, model))

  test "accepts every supported model", %{previous: previous} do
    for model <- Anthropic.supported_models() do
      put_model(previous, model)
      assert :ok = Anthropic.validate_config!()
    end
  end

  test "rejects models that refuse a forced tool_choice, like Sonnet 5.5", %{previous: previous} do
    put_model(previous, "claude-sonnet-5-5")
    assert_raise ArgumentError, ~r/claude-sonnet-5-5/, &Anthropic.validate_config!/0
  end
end
