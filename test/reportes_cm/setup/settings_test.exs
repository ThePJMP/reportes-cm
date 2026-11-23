defmodule ReportesCm.Setup.SettingsTest do
  use ReportesCm.DataCase, async: false

  alias ReportesCm.Accounts
  alias ReportesCm.AI.Anthropic
  alias ReportesCm.Setup.Settings

  setup do
    # Sin config de entorno, para que la BD sea la fuente.
    env = Application.get_env(:reportes_cm, Anthropic)
    Application.put_env(:reportes_cm, Anthropic, Keyword.take(env, [:req_options]))
    on_exit(fn -> Application.put_env(:reportes_cm, Anthropic, env) end)

    %{admin: Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")}
  end

  defp plain_user do
    Ash.Seed.seed!(ReportesCm.Accounts.User, %{
      email: "otro@iglesia.mx",
      hashed_password: Bcrypt.hash_pwd_salt("supersecreta1"),
      confirmed_at: DateTime.utc_now()
    })
  end

  test "stores the key encrypted, never in plain text", %{admin: admin} do
    {:ok, _} = Settings.save(%{anthropic_api_key: "sk-ant-secreta-1234"}, admin)

    %{rows: [[raw]]} =
      Ecto.Adapters.SQL.query!(
        ReportesCm.Repo,
        "SELECT encrypted_anthropic_api_key FROM settings"
      )

    refute raw =~ "sk-ant-secreta"
    assert Settings.current().anthropic_api_key == "sk-ant-secreta-1234"
  end

  test "a blank key keeps the current one; there is only one row", %{admin: admin} do
    {:ok, _} = Settings.save(%{anthropic_api_key: "sk-ant-uno"}, admin)
    {:ok, _} = Settings.save(%{anthropic_api_key: "", anthropic_model: "claude-opus-5"}, admin)

    assert Settings.current().anthropic_api_key == "sk-ant-uno"
    assert Settings.current().anthropic_model == "claude-opus-5"
    assert length(Ash.read!(Settings, authorize?: false)) == 1
  end

  test "rejects unsupported models", %{admin: admin} do
    assert {:error, _} = Settings.save(%{anthropic_model: "claude-sonnet-5-5"}, admin)
  end

  test "non-admins can neither read nor write" do
    user = plain_user()

    assert {:error, %Ash.Error.Forbidden{}} =
             Settings.save(%{anthropic_model: "claude-opus-5"}, user)

    assert Ash.read!(Settings, actor: user) == []
    assert Ash.read!(Settings, actor: nil) == []
  end

  test "Anthropic uses the DB model and key over config", %{admin: admin} do
    assert Anthropic.model() == "claude-sonnet-5"
    assert {:error, :missing_api_key} = Anthropic.messages(%{})

    {:ok, _} =
      Settings.save(%{anthropic_api_key: "sk-db", anthropic_model: "claude-opus-5"}, admin)

    assert Anthropic.model() == "claude-opus-5"

    test = self()

    Req.Test.stub(Anthropic, fn conn ->
      send(test, {:key, Plug.Conn.get_req_header(conn, "x-api-key")})
      Req.Test.json(conn, %{"content" => []})
    end)

    assert {:ok, _} = Anthropic.messages(%{max_tokens: 1, messages: []})
    assert_received {:key, ["sk-db"]}
  end
end
