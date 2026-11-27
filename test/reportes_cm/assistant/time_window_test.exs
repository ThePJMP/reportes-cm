defmodule ReportesCm.Assistant.TimeWindowTest do
  @moduledoc "Week boundaries in the organization's zone: local midnight, DST and the current week."
  use ExUnit.Case, async: true

  alias ReportesCm.Assistant.Queries
  alias ReportesCm.Metrics

  defp utc(date, time), do: DateTime.new!(date, time, "Etc/UTC")

  describe "last_complete_week/2 derives today from the organization's zone" do
    test "the current week is incomplete: on Wednesday it is the previous Monday" do
      assert Queries.last_complete_week("America/Cancun", utc(~D[2026-11-25], ~T[15:00:00])) ==
               ~D[2026-11-16]
    end

    test "Sunday evening in Cancun is still the current week although UTC is already Monday" do
      # 2026-11-23 01:00Z = Sunday 20:00 in Cancun: the week of the 16th is not complete yet.
      assert Queries.last_complete_week("America/Cancun", utc(~D[2026-11-23], ~T[01:00:00])) ==
               ~D[2026-11-09]
    end

    test "Monday just after local midnight completes the previous week, UTC date notwithstanding" do
      # 05:30Z = Monday 00:30 in Cancun.
      assert Queries.last_complete_week("America/Cancun", utc(~D[2026-11-23], ~T[05:30:00])) ==
               ~D[2026-11-16]

      # 04:59Z = Sunday 23:59 in Cancun, a minute earlier.
      assert Queries.last_complete_week("America/Cancun", utc(~D[2026-11-23], ~T[04:59:00])) ==
               ~D[2026-11-09]
    end

    test "the UTC date can be a day ahead of the local one" do
      # Monday 03:00Z is still Sunday in New York (EST, UTC-5).
      assert Queries.last_complete_week("America/New_York", utc(~D[2026-11-23], ~T[03:00:00])) ==
               ~D[2026-11-09]
    end
  end

  describe "window/3 starts at local midnight" do
    test "Cancun (UTC-5, no DST)" do
      {from, to} = Queries.window(~D[2026-11-16], 40, "America/Cancun")
      assert from == utc(~D[2026-02-09], ~T[05:00:00])
      assert to == utc(~D[2026-11-23], ~T[05:00:00])
    end

    test "New York around the November fall-back: that week is 169 hours long" do
      {from, to} = Queries.window(~D[2026-10-26], 0, "America/New_York")
      # Monday 10-26 00:00 EDT (UTC-4) to Monday 11-02 00:00 EST (UTC-5).
      assert from == utc(~D[2026-10-26], ~T[04:00:00])
      assert to == utc(~D[2026-11-02], ~T[05:00:00])
      assert DateTime.diff(to, from, :hour) == 169
    end

    test "New York around the March spring-forward: that week is 167 hours long" do
      {from, to} = Queries.window(~D[2026-03-02], 0, "America/New_York")
      assert from == utc(~D[2026-03-02], ~T[05:00:00])
      assert to == utc(~D[2026-03-09], ~T[04:00:00])
      assert DateTime.diff(to, from, :hour) == 167
    end

    test "a midnight that does not exist falls to the first instant after the gap" do
      # Sao Paulo skipped 2018-11-04 00:00 (DST began): local midnight is 01:00 -02.
      {from, _to} = Queries.window(~D[2018-11-05], 1, "America/Sao_Paulo")
      assert from == utc(~D[2018-10-29], ~T[03:00:00])
      {_from, to} = Queries.window(~D[2018-10-28], 0, "America/Sao_Paulo")
      assert to == utc(~D[2018-11-04], ~T[03:00:00])
    end
  end

  describe "weeks are Monday to Sunday in local time across DST" do
    test "Sunday 23:30 before the fall-back belongs to the week that ends, not the next" do
      # 2026-11-02 04:30Z = Sunday 2026-11-01 23:30 EST (after the 02:00 fall-back).
      assert Metrics.monday(utc(~D[2026-11-02], ~T[04:30:00]), "America/New_York") ==
               ~D[2026-10-26]

      # 05:00Z is Monday 00:00 EST: the next week.
      assert Metrics.monday(utc(~D[2026-11-02], ~T[05:00:00]), "America/New_York") ==
               ~D[2026-11-02]
    end

    test "Sunday 23:30 before the spring-forward is still the week that ends" do
      # 2026-03-09 03:30Z = Sunday 2026-03-08 23:30 EDT.
      assert Metrics.monday(utc(~D[2026-03-09], ~T[03:30:00]), "America/New_York") ==
               ~D[2026-03-02]

      assert Metrics.monday(utc(~D[2026-03-09], ~T[04:00:00]), "America/New_York") ==
               ~D[2026-03-09]
    end

    test "window bounds and week bucketing agree on every boundary instant" do
      {from, to} = Queries.window(~D[2026-10-26], 0, "America/New_York")
      last_inside = DateTime.add(to, -1, :second)

      assert Metrics.monday(from, "America/New_York") == ~D[2026-10-26]
      assert Metrics.monday(last_inside, "America/New_York") == ~D[2026-10-26]
      assert Metrics.monday(to, "America/New_York") == ~D[2026-11-02]
    end
  end

  test "monday_of/1 normalizes any date to its Monday" do
    assert Metrics.monday_of(~D[2026-11-22]) == ~D[2026-11-16]
    assert Metrics.monday_of(~D[2026-11-16]) == ~D[2026-11-16]
  end
end
