defmodule ReportesCm.ReleaseTest do
  use ReportesCm.DataCase, async: false

  alias ReportesCm.{Release, Repo}
  alias ReportesCm.Setup.{Campus, Organization}

  defp demo_on do
    Application.put_env(:reportes_cm, :demo_mode, true)
    on_exit(fn -> Application.delete_env(:reportes_cm, :demo_mode) end)
  end

  test "refuses to load demo data outside demo mode" do
    assert_raise RuntimeError, ~r/DEMO_MODE/, &Release.seed_demo/0
    assert Ash.read!(Organization, authorize?: false) == []
  end

  test "creates the English demo organization with 40 groups, idempotently" do
    demo_on()
    Release.seed_demo()
    Release.seed_demo()

    assert [%{name: "Demo Church", language: "en", currency: "USD"}] =
             Ash.read!(Organization, authorize?: false)

    assert length(Ash.read!(Campus, authorize?: false)) == 40
  end

  test "refuses an organization with real integration settings" do
    demo_on()
    ReportesCm.SetupFixtures.organization!()
    assert_raise RuntimeError, ~r/not a demo database/, &Release.seed_demo/0
  end

  test "refuses a real-looking organization even without integration credentials" do
    demo_on()

    ReportesCm.Setup.create_organization!(
      %{name: "Iglesia Real", timezone: "America/New_York", language: "en", currency: "USD"},
      authorize?: false
    )

    assert_raise RuntimeError, ~r/not a demo database/, &Release.seed_demo/0
    assert Ash.read!(Campus, authorize?: false) == []
  end

  test "repeating it duplicates no reports or campuses" do
    demo_on()
    Release.seed_demo()

    count = fn ->
      {length(Ash.read!(Campus, authorize?: false)), Repo.aggregate("reports", :count)}
    end

    before = count.()
    Release.seed_demo()
    assert count.() == before
  end
end
