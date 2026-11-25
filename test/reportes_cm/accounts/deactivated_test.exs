defmodule ReportesCm.Accounts.DeactivatedTest do
  use ReportesCmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ReportesCm.Accounts
  alias ReportesCm.Accounts.User

  defp sign_in(email, password \\ "supersecreta1") do
    strategy = AshAuthentication.Info.strategy!(User, :password)

    AshAuthentication.Strategy.action(strategy, :sign_in, %{
      "email" => email,
      "password" => password
    })
  end

  setup do
    admin = Accounts.ensure_admin!("admin@iglesia.mx", "supersecreta1")
    {:ok, viewer} = Accounts.ensure_user("viewer@iglesia.mx", "supersecreta1", :viewer, [])
    %{admin: admin, viewer: viewer}
  end

  defp deactivate(admin, user),
    do: {:ok, _} = Accounts.update_user(admin, user, %{"active" => false})

  test "an active user still signs in and loads from a token", %{viewer: viewer} do
    assert {:ok, user} = sign_in("viewer@iglesia.mx")
    {:ok, token, _} = AshAuthentication.Jwt.token_for_user(user)

    assert {:ok, loaded} =
             AshAuthentication.subject_to_user(AshAuthentication.user_to_subject(viewer), User)

    assert loaded.id == viewer.id
    assert is_binary(token)
  end

  test "there is no remember-me sign-in that would skip the active filter" do
    refute Ash.Resource.Info.action(User, :sign_in_with_remember_me)
    assert AshAuthentication.Info.strategy(User, :remember_me) == :error
  end

  test "an inactive user cannot sign in even with the right password", %{
    admin: admin,
    viewer: viewer
  } do
    deactivate(admin, viewer)
    assert {:error, _} = sign_in("viewer@iglesia.mx")
  end

  test "a subject issued while active no longer resolves after deactivation", %{
    admin: admin,
    viewer: viewer
  } do
    subject = AshAuthentication.user_to_subject(viewer)
    deactivate(admin, viewer)
    assert {:error, _} = AshAuthentication.subject_to_user(subject, User)
  end

  test "an inactive user cannot reset their password", %{admin: admin, viewer: viewer} do
    strategy = AshAuthentication.Info.strategy!(User, :password)
    {:ok, reset_token} = AshAuthentication.Strategy.Password.reset_token_for(strategy, viewer)
    deactivate(admin, viewer)

    assert {:error, _} =
             AshAuthentication.Strategy.action(strategy, :reset, %{
               "reset_token" => reset_token,
               "password" => "nuevaclave123",
               "password_confirmation" => "nuevaclave123"
             })

    assert {:error, _} = sign_in("viewer@iglesia.mx", "nuevaclave123")
  end

  test "an open session is redirected after the user is deactivated", %{
    conn: conn,
    admin: admin,
    viewer: viewer
  } do
    {:ok, user} = sign_in("viewer@iglesia.mx")

    conn =
      conn
      |> Phoenix.ConnTest.init_test_session(%{})
      |> AshAuthentication.Plug.Helpers.store_in_session(user)

    assert {:ok, _view, _} = live(conn, "/assistant")
    deactivate(admin, viewer)
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, "/assistant")
  end
end
