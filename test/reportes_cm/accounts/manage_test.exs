defmodule ReportesCm.Accounts.ManageTest do
  use ReportesCm.DataCase, async: false

  alias ReportesCm.Accounts
  alias ReportesCm.Accounts.User

  @campus "7c9e6679-7425-40de-944b-e07fc1f90ae7"

  defp seed(email, attrs \\ %{}) do
    Ash.Seed.seed!(User, Map.merge(%{email: email, hashed_password: "x"}, attrs))
  end

  defp new_params(email, role \\ "viewer") do
    %{"email" => email, "password" => "secreto123", "role" => role, "campus_ids" => [@campus]}
  end

  defp collect_sql(acc) do
    receive do
      {:sql, q} -> collect_sql([q | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  setup do
    %{admin: seed("admin@x.mx", %{role: :admin})}
  end

  describe "authorization" do
    test "admin lists, creates and updates users", %{admin: admin} do
      assert {:ok, user} = Accounts.create_user(admin, new_params("p@x.mx", "coordinator"))
      assert user.role == :coordinator
      assert user.campus_ids == [@campus]
      assert user.confirmed_at
      assert Bcrypt.verify_pass("secreto123", user.hashed_password)

      assert {:ok, user} =
               Accounts.update_user(admin, user, %{
                 "role" => "viewer",
                 "campus_ids" => [],
                 "active" => "false"
               })

      assert {user.role, user.campus_ids, user.active} == {:viewer, [], false}
      assert "admin@x.mx" in Enum.map(Accounts.list_users(admin), &to_string(&1.email))
    end

    test "non-admin actors are forbidden" do
      target = seed("t@x.mx")

      for actor <- [
            seed("c@x.mx", %{role: :coordinator}),
            seed("v@x.mx"),
            seed("old@x.mx", %{role: :admin, active: false}),
            nil
          ] do
        assert {:error, %Ash.Error.Forbidden{}} =
                 Accounts.create_user(actor, new_params("n@x.mx"))

        assert {:error, %Ash.Error.Forbidden{}} =
                 Accounts.update_user(actor, target, %{"role" => "admin"})

        assert Accounts.list_users(actor) == []
      end

      assert Ash.reload!(target, authorize?: false).role == :viewer
    end

    test "a stale admin struct is re-checked against the DB", %{admin: admin} do
      other = seed("other@x.mx", %{role: :admin})
      # a third admin keeps the last-admin guard out of the way
      _third = seed("third@x.mx", %{role: :admin})
      target = seed("t@x.mx")
      {:ok, _} = Accounts.update_user(other, admin, %{"role" => "viewer"})

      # `admin` still says role: :admin in memory (e.g. an open tab).
      assert {:error, %Ash.Error.Forbidden{}} =
               Accounts.update_user(admin, other, %{"role" => "viewer"})

      assert {:error, %Ash.Error.Forbidden{}} =
               Accounts.update_user(admin, admin, %{"role" => "admin"})

      assert {:error, %Ash.Error.Forbidden{}} =
               Accounts.create_user(admin, new_params("n@x.mx"))

      {:ok, _} = Accounts.update_user(other, admin, %{"role" => "admin", "active" => false})

      assert {:error, %Ash.Error.Forbidden{}} =
               Accounts.update_user(admin, target, %{"role" => "admin"})

      assert Ash.reload!(other, authorize?: false).role == :admin
      assert Ash.reload!(target, authorize?: false).role == :viewer
    end
  end

  describe "validation" do
    test "unknown role string is rejected by the actions", %{admin: admin} do
      assert {:error, %Ash.Error.Invalid{}} =
               Accounts.create_user(admin, new_params("r@x.mx", "root"))

      user = seed("u@x.mx")

      assert {:error, %Ash.Error.Invalid{}} =
               Accounts.update_user(admin, user, %{"role" => "root"})
    end

    test "short password, bad campus id and duplicate email are errors", %{admin: admin} do
      assert {:error, _} =
               Accounts.create_user(admin, Map.put(new_params("s@x.mx"), "password", "corta"))

      assert {:error, _} =
               Accounts.create_user(admin, Map.put(new_params("b@x.mx"), "campus_ids", ["nope"]))

      assert {:ok, _} = Accounts.create_user(admin, new_params("d@x.mx"))
      assert {:error, _} = Accounts.create_user(admin, new_params("D@x.mx"))
    end
  end

  describe "last active admin guard" do
    test "the only active admin cannot be demoted or deactivated", %{admin: admin} do
      for params <- [
            %{"role" => "coordinator"},
            %{"role" => "viewer"},
            %{"active" => "false"},
            %{"role" => "viewer", "active" => "false"}
          ] do
        assert {:error, _} = Accounts.update_user(admin, admin, params)
        assert Accounts.admin_exists?()
      end

      # a stale struct (loaded before a promotion) must not bypass the guard
      stale = %{admin | role: :viewer}
      assert {:error, _} = Accounts.update_user(admin, stale, %{"role" => "coordinator"})
      assert Accounts.admin_exists?()

      # an inactive admin does not count as a remaining admin
      seed("old@x.mx", %{role: :admin, active: false})
      assert {:error, _} = Accounts.update_user(admin, admin, %{"active" => "false"})
      assert Accounts.admin_exists?()
    end

    # The sandbox shares one connection, so a real race test would pass even without the lock;
    # instead assert the lock comes first, then the re-read, then the write, in one transaction.
    test "the guard takes the advisory lock before re-reading admins and writing", %{admin: admin} do
      other = seed("otro@x.mx", %{role: :admin})
      test_pid = self()
      handler = "lock-order-#{inspect(test_pid)}"

      :telemetry.attach(
        handler,
        [:reportes_cm, :repo, :query],
        fn _event, _measure, meta, _ ->
          if self() == test_pid, do: send(test_pid, {:sql, meta.query})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:ok, _} = Accounts.update_user(admin, other, %{"active" => "false"})
      :telemetry.detach(handler)

      sql = collect_sql([])
      lock = Enum.find_index(sql, &(&1 =~ "pg_advisory_xact_lock"))
      # the guard's admin re-read (an exists?), not the actor reload done before begin
      read = Enum.find_index(sql, &(&1 =~ ~r/SELECT TRUE FROM "users"/))
      write = Enum.find_index(sql, &(&1 =~ ~r/^UPDATE "users"/))
      begin = Enum.find_index(sql, &(&1 =~ ~r/^(begin|SAVEPOINT)/i))
      commit = Enum.find_index(sql, &(&1 =~ ~r/^(commit|RELEASE SAVEPOINT)/i))

      assert Enum.all?([begin, lock, read, write, commit], &is_integer/1),
             inspect(sql, pretty: true)

      assert begin < lock and lock < read and read < write and write < commit,
             inspect(sql, pretty: true)
    end

    test "with two active admins, one can be deactivated or demoted", %{admin: admin} do
      other = seed("otro@x.mx", %{role: :admin})

      assert {:ok, %{active: false} = other} =
               Accounts.update_user(admin, other, %{"active" => "false"})

      assert {:error, _} = Accounts.update_user(admin, admin, %{"role" => "viewer"})

      assert {:ok, _} = Accounts.update_user(admin, other, %{"active" => "true"})
      assert {:ok, %{role: :viewer}} = Accounts.update_user(admin, admin, %{"role" => "viewer"})
      assert Accounts.admin_exists?()
    end
  end
end
