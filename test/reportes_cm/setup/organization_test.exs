defmodule ReportesCm.Setup.OrganizationTest do
  @moduledoc "Characterization of `Organization`: pins accepted attributes and columns before the model changes."
  use ReportesCm.DataCase, async: true

  alias ReportesCm.Setup.Organization

  defp accepted(action),
    do: Organization |> Ash.Resource.Info.action(action) |> Map.fetch!(:accept) |> Enum.sort()

  # Keys are encrypted (AshCloak): not accepted directly, they come in as arguments.
  @base ~w(cm_email currency language name report_chat_id summary_day timezone waha_session waha_url)a
  @tuning ~w(correction_window_days outlier_factor outlier_min_weeks publish_notes)a

  test "accepted attributes per action" do
    assert accepted(:create) == Enum.sort(@base ++ @tuning)
    assert accepted(:update) == Enum.sort(@base ++ @tuning)
  end

  test "columns of the organizations table" do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        ReportesCm.Repo,
        "select column_name from information_schema.columns where table_name = 'organizations'"
      )

    base =
      ~w(cm_email encrypted_cm_api_key encrypted_waha_api_key encrypted_waha_webhook_secret id currency inserted_at language name report_chat_id summary_day timezone updated_at waha_session waha_url)

    assert rows |> List.flatten() |> Enum.sort() ==
             Enum.sort(base ++ Enum.map(@tuning, &Atom.to_string/1))
  end

  test "whatsapp?/1 needs a WAHA url and a session" do
    alias ReportesCm.Setup.Organization

    assert Organization.whatsapp?(%{waha_url: "http://w", waha_session: "s"})
    refute Organization.whatsapp?(%{waha_url: "http://w", waha_session: nil})
    refute Organization.whatsapp?(%{waha_url: "", waha_session: "s"})
    refute Organization.whatsapp?(nil)
  end
end
