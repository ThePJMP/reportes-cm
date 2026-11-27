defmodule ReportesCm.Reports.ChecksTest do
  use ReportesCm.DataCase, async: true

  import ReportesCm.SetupFixtures

  alias ReportesCm.Reports.{Checks, CmRecord, Report, ReportRecord}

  setup do: %{org: organization!()}

  # One week (Monday–Sunday) per value, going back from the week of Monday 2026-11-16.
  defp history!(org, values, opts \\ []) do
    campus = opts[:campus] || 518

    for {v, i} <- values |> Enum.reverse() |> Enum.with_index() do
      CmRecord
      |> Ash.Changeset.for_create(:upsert, %{
        organization_id: org.id,
        cm_id: campus * 1000 + i,
        campus_cm_id: campus,
        category_cm_id: 103,
        service_at: DateTime.new!(Date.add(~D[2026-11-16], -7 * i + 3), ~T[15:00:00]),
        week_reference: 2700 - i,
        value: v
      })
      |> Ash.create!(authorize?: false)
    end
  end

  describe "outliers/4" do
    test "flags a value far above the recent median", %{org: org} do
      history!(org, [10, 9, 11, 10, 12])

      assert [%{category_cm_id: 103, value: 100, usual: 10}] =
               Checks.outliers(org, 518, ~D[2026-11-23], %{103 => 100})
    end

    test "does not flag a normal value, a small one, or a campus with little history", %{org: org} do
      history!(org, [10, 9, 11, 10, 12])
      assert [] = Checks.outliers(org, 518, ~D[2026-11-23], %{103 => 25})

      history!(org, [1, 1, 1, 1, 1], campus: 94)
      assert [] = Checks.outliers(org, 94, ~D[2026-11-23], %{103 => 6})

      history!(org, [10, 10], campus: 7)
      assert [] = Checks.outliers(org, 7, ~D[2026-11-23], %{103 => 100})
    end

    test "uses the organization's factor and minimum weeks", %{org: org} do
      history!(org, [10, 9, 11, 10, 12])

      org = %{org | outlier_factor: 20}
      assert [] = Checks.outliers(org, 518, ~D[2026-11-23], %{103 => 100})

      org = %{org | outlier_factor: 3, outlier_min_weeks: 6}
      assert [] = Checks.outliers(org, 518, ~D[2026-11-23], %{103 => 100})
    end
  end

  describe "outliers/4 with CM weeks one above the formula" do
    test "the previous Thursday still counts as history", %{org: org} do
      # Thursdays 2026-10-15..11-19, each filed by CM under week = formula + 1
      for {v, i} <- Enum.with_index([10, 9, 11, 10, 12, 10]) do
        date = Date.add(~D[2026-11-19], -7 * i)

        CmRecord
        |> Ash.Changeset.for_create(:upsert, %{
          organization_id: org.id,
          cm_id: 9000 + i,
          campus_cm_id: 77,
          category_cm_id: 103,
          service_at: DateTime.new!(date, ~T[20:00:00]),
          week_reference: ReportesCm.ChurchMetrics.History.week_reference(date) + 1,
          value: v
        })
        |> Ash.create!(authorize?: false)
      end

      # reported for Thursday 11-26: all six earlier Thursdays are history, including 11-19
      assert [%{usual: 10}] = Checks.outliers(org, 77, ~D[2026-11-26], %{103 => 100})
      # with min weeks 6 the 11-19 week must count (it is dropped if compared by formula week)
      assert [%{}] =
               Checks.outliers(%{org | outlier_min_weeks: 6}, 77, ~D[2026-11-26], %{103 => 100})
    end
  end

  describe "prior_date/3 and previous_values/4" do
    defp posted_report!(org, chat_id, age_days) do
      report =
        Ash.create!(
          Report,
          %{
            organization_id: org.id,
            message_id: "m-#{System.unique_integer([:positive])}",
            chat_id: chat_id,
            text: "x",
            received_at: DateTime.utc_now()
          },
          action: :hold,
          authorize?: false
        )

      record =
        Ash.create!(
          ReportRecord,
          %{
            report_id: report.id,
            campus_cm_id: 518,
            category_cm_id: 103,
            date: ~D[2026-11-16],
            value: 5
          },
          authorize?: false
        )
        |> Ash.update!(%{cm_record_id: 1}, action: :mark_posted, authorize?: false)

      ReportesCm.Repo.query!(
        "update report_records set inserted_at = now() - ($1 || ' days')::interval where id = $2",
        [to_string(age_days), Ecto.UUID.dump!(record.id)]
      )

      report
    end

    test "finds the last published report inside the window only", %{org: org} do
      posted_report!(org, "a@c.us", 3)
      assert ~D[2026-11-16] = Checks.prior_date(org, "a@c.us", 518)
      assert is_nil(Checks.prior_date(org, "b@c.us", 518))
      assert is_nil(Checks.prior_date(org, "a@c.us", 221))
      assert is_nil(Checks.prior_date(%{org | correction_window_days: 2}, "a@c.us", 518))
    end

    test "previous values come from other reports", %{org: org} do
      first = posted_report!(org, "a@c.us", 3)
      other = posted_report!(org, "a@c.us", 1)

      assert %{103 => 5} = Checks.previous_values(org, other.id, 518, ~D[2026-11-16])
      assert %{103 => 5} = Checks.previous_values(org, first.id, 518, ~D[2026-11-16])
      assert %{} == Checks.previous_values(org, first.id, 518, ~D[2026-11-09])
    end
  end
end
