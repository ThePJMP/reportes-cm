defmodule ReportesCm.Assistant.MessageTest do
  # Characterization: locks in current Message behavior before the memory/follow-up work.
  use ReportesCm.DataCase, async: true

  alias ReportesCm.Assistant

  defp add!(user_id, role, content),
    do:
      Assistant.add_message!(%{user_id: user_id, role: role, content: content}, authorize?: false)

  test "add accepts exactly user_id, role and content" do
    uid = Ecto.UUID.generate()
    msg = add!(uid, :user, "hola")
    assert %{user_id: ^uid, role: :user, content: "hola", inserted_at: %DateTime{}} = msg

    {:error, error} =
      Assistant.add_message(%{user_id: uid, role: :user, content: "x", id: Ecto.UUID.generate()},
        authorize?: false
      )

    assert Exception.message(error) =~ "id"
  end

  test "role must be :user or :assistant, content and user_id are required" do
    uid = Ecto.UUID.generate()

    assert {:error, _} =
             Assistant.add_message(%{user_id: uid, role: :system, content: "x"},
               authorize?: false
             )

    assert {:error, _} = Assistant.add_message(%{user_id: uid, role: :user}, authorize?: false)
    assert {:error, _} = Assistant.add_message(%{role: :user, content: "x"}, authorize?: false)
  end

  # Quirk: with the optional `limit` omitted, a trailing opts list is taken as the limit,
  # so callers (AssistantLive) always pass it explicitly.
  test "recent returns the newest first, only for that user, capped by limit" do
    a = Ecto.UUID.generate()
    b = Ecto.UUID.generate()
    for n <- 1..3, do: add!(a, :user, "a#{n}")
    add!(b, :user, "b1")

    contents = a |> Assistant.recent_messages!(2, authorize?: false) |> Enum.map(& &1.content)
    assert contents == ["a3", "a2"]
    assert [%{content: "b1"}] = Assistant.recent_messages!(b, 50, authorize?: false)
    assert length(Assistant.recent_messages!(a, 50, authorize?: false)) == 3
  end
end
