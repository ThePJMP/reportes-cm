defmodule ReportesCm.Reports.ResolverTest do
  @moduledoc """
  T5 — El código decide qué es verdad: de la extracción de Claude (conteos
  por rol) a valores por categoría de Church Metrics, con el total del líder
  como verificación. Puro: sin base de datos ni red.
  """
  use ExUnit.Case, async: true

  import ReportesCm.ReportFixtures

  alias ReportesCm.Reports.Resolver

  # Thursday 20 Nov 2026, 21:30 in Cancún.
  @received_at ~U[2026-11-21 03:30:00Z]
  @thursday ~D[2026-11-20]

  setup do
    %{mapping: red_neftali_mapping(), ids: category_ids()}
  end

  defp group(attrs) do
    Map.merge(
      %{
        "group" => "CJ 518",
        "date" => nil,
        "roles" => %{},
        "unknown_roles" => [],
        "total" => nil
      },
      attrs
    )
  end

  defp extraction(groups, extra \\ %{}),
    do: Map.merge(%{"is_report" => true, "groups" => groups}, extra)

  describe "the 8 real reports" do
    for n <- 1..8 do
      @n n
      test "report #{n} resolves to the expected categories", %{mapping: mapping} do
        %{extraction: extraction, expected: expected} = report(@n)

        assert [{:ok, resolution}] = Resolver.resolve(extraction, mapping, @received_at)
        assert resolution.values == expected
        assert resolution.date == @thursday
      end
    end

    test "each one finds its campus despite how the group was written", %{mapping: mapping} do
      found =
        for %{extraction: extraction} <- reports() do
          [{:ok, %{campus: campus}}] = Resolver.resolve(extraction, mapping, @received_at)
          campus.cm_id
        end

      assert found == [221, 222, 223, 65, 518, 227, 94, 232]
    end
  end

  describe "finding the group" do
    test "ignores case, spaces, dots and accents", %{mapping: mapping} do
      for written <- ["cj 518", "CJ518", "Cj. 518", "CJ-518", " cj  518 "] do
        assert [{:ok, %{campus: %{cm_id: 518}}}] =
                 Resolver.resolve(
                   extraction([
                     group(%{"group" => written, "roles" => %{"joven" => 1}, "total" => 1})
                   ]),
                   mapping,
                   @received_at
                 ),
               "no encontró #{inspect(written)}"
      end
    end

    test "uses the aliases the admin configured", %{mapping: mapping} do
      assert [{:ok, %{campus: %{cm_id: 222}}}] =
               Resolver.resolve(
                 extraction([
                   group(%{"group" => "haciendas", "roles" => %{"joven" => 1}, "total" => 1})
                 ]),
                 mapping,
                 @received_at
               )
    end

    test "does not guess between similar names (HCJ 232 is not CJ 232)", %{mapping: mapping} do
      assert [{:needs_review, %{reasons: [:unknown_group], group: "CJ 232"}}] =
               Resolver.resolve(
                 extraction([
                   group(%{"group" => "CJ 232", "roles" => %{"joven" => 1}, "total" => 1})
                 ]),
                 mapping,
                 @received_at
               )
    end

    test "an unknown group goes to review", %{mapping: mapping} do
      assert [{:needs_review, %{reasons: [:unknown_group], campus: nil}}] =
               Resolver.resolve(
                 extraction([
                   group(%{"group" => "Célula Nueva", "roles" => %{"joven" => 3}, "total" => 3})
                 ]),
                 mapping,
                 @received_at
               )
    end
  end

  describe "the leader's total" do
    test "a mismatch goes to review with both numbers", %{mapping: mapping} do
      assert [{:needs_review, review}] =
               Resolver.resolve(
                 extraction([group(%{"roles" => %{"lider" => 2, "joven" => 7}, "total" => 10})]),
                 mapping,
                 @received_at
               )

      assert review.reasons == [:total_mismatch]
      assert review.sum == 9
      assert review.total == 10
      assert review.campus.cm_id == 518
    end

    test "without a total, a report that covers every category is fine", %{
      mapping: mapping,
      ids: ids
    } do
      roles = %{"supervisor" => 1, "lider" => 2, "joven" => 6, "invitado" => 0}

      assert [{:ok, %{values: values}}] =
               Resolver.resolve(extraction([group(%{"roles" => roles})]), mapping, @received_at)

      assert values == %{
               ids.supervisores => 1,
               ids.lideres => 2,
               ids.jovenes => 6,
               ids.invitados => 0
             }
    end

    test "without a total, what is not mentioned is 0", %{mapping: mapping, ids: ids} do
      assert [{:ok, %{values: values}}] =
               Resolver.resolve(
                 extraction([group(%{"roles" => %{"lider" => 2, "joven" => 6}})]),
                 mapping,
                 @received_at
               )

      assert values == %{
               ids.supervisores => 0,
               ids.lideres => 2,
               ids.jovenes => 6,
               ids.invitados => 0
             }
    end
  end

  describe "default campus (the leader's)" do
    test "is used when the message names no group", %{mapping: mapping} do
      default = Enum.find(mapping.campuses, &(&1.cm_id == 518))

      assert [{:ok, %{campus: ^default}}] =
               Resolver.resolve(
                 extraction([group(%{"group" => nil, "roles" => %{"joven" => 3}})]),
                 mapping,
                 @received_at,
                 [default]
               )
    end

    test "without it, an unnamed group goes to review", %{mapping: mapping} do
      assert [{:needs_review, %{reasons: [:unknown_group]}}] =
               Resolver.resolve(
                 extraction([group(%{"group" => nil, "roles" => %{"joven" => 3}})]),
                 mapping,
                 @received_at
               )
    end

    test "naming a different campus than the leader's goes to review", %{mapping: mapping} do
      own = Enum.find(mapping.campuses, &(&1.cm_id == 221))

      assert [{:needs_review, %{reasons: [:other_campus], own_campuses: [^own]}}] =
               Resolver.resolve(
                 extraction([group(%{"group" => "CJ 518", "roles" => %{"joven" => 3}})]),
                 mapping,
                 @received_at,
                 [own]
               )
    end

    test "naming the leader's own campus is fine", %{mapping: mapping} do
      own = Enum.find(mapping.campuses, &(&1.cm_id == 518))

      assert [{:ok, %{campus: ^own}}] =
               Resolver.resolve(
                 extraction([group(%{"group" => "CJ 518", "roles" => %{"joven" => 3}})]),
                 mapping,
                 @received_at,
                 [own]
               )
    end

    test "with several campuses, an unnamed group is not guessed; a named own one is fine", %{
      mapping: mapping
    } do
      own = Enum.filter(mapping.campuses, &(&1.cm_id in [518, 221]))
      roles = %{"joven" => 3}

      assert [{:needs_review, %{reasons: [:unknown_group]}}] =
               Resolver.resolve(
                 extraction([group(%{"group" => nil, "roles" => roles})]),
                 mapping,
                 @received_at,
                 own
               )

      assert [{:ok, %{campus: %{cm_id: 518}}}] =
               Resolver.resolve(
                 extraction([group(%{"group" => "CJ 518", "roles" => roles})]),
                 mapping,
                 @received_at,
                 own
               )
    end

    test "a group the message does name wins; an unknown one is not replaced", %{
      mapping: mapping
    } do
      default = Enum.find(mapping.campuses, &(&1.cm_id == 518))

      assert [{:needs_review, %{reasons: [:unknown_group]}}] =
               Resolver.resolve(
                 extraction([group(%{"group" => "HdC", "roles" => %{"joven" => 3}})]),
                 mapping,
                 @received_at,
                 [default]
               )
    end
  end

  describe "roles" do
    test "several roles add up into one category", %{mapping: mapping, ids: ids} do
      roles = %{"joven" => 4, "apoyo" => 1, "anfitrion" => 2, "lider" => 1, "sublider" => 1}

      assert [{:ok, %{values: values}}] =
               Resolver.resolve(
                 extraction([group(%{"roles" => roles, "total" => 9})]),
                 mapping,
                 @received_at
               )

      assert values[ids.jovenes] == 7
      assert values[ids.lideres] == 2
    end

    test "a role Claude could not map goes to review", %{mapping: mapping} do
      assert [{:needs_review, %{reasons: [:unknown_role], unknown_roles: ["músico"]}}] =
               Resolver.resolve(
                 extraction([
                   group(%{
                     "roles" => %{"joven" => 5},
                     "unknown_roles" => [%{"label" => "músico", "count" => 1}],
                     "total" => 6
                   })
                 ]),
                 mapping,
                 @received_at
               )
    end
  end

  describe "dates" do
    test "without a date, it is the local date when the message arrived", %{mapping: mapping} do
      # 21:30 in Cancún is still Thursday even though it is already Friday in UTC.
      assert [{:ok, %{date: @thursday}}] =
               Resolver.resolve(
                 extraction([group(%{"roles" => %{"joven" => 1}, "total" => 1})]),
                 mapping,
                 @received_at
               )
    end

    test "a date in the message within the last 14 days is used", %{mapping: mapping} do
      assert [{:ok, %{date: ~D[2026-11-13]}}] =
               Resolver.resolve(
                 extraction([
                   group(%{"date" => "2026-11-13", "roles" => %{"joven" => 1}, "total" => 1})
                 ]),
                 mapping,
                 @received_at
               )
    end

    test "a future date or one older than 14 days goes to review", %{mapping: mapping} do
      for date <- ["2026-11-27", "2026-11-01"] do
        assert [{:needs_review, %{reasons: [:invalid_date]}}] =
                 Resolver.resolve(
                   extraction([
                     group(%{"date" => date, "roles" => %{"joven" => 1}, "total" => 1})
                   ]),
                   mapping,
                   @received_at
                 ),
               "aceptó #{date}"
      end
    end
  end

  describe "special messages" do
    test "something that is not a report is ignored", %{mapping: mapping} do
      assert :ignore =
               Resolver.resolve(%{"is_report" => false, "groups" => []}, mapping, @received_at)

      assert :ignore = Resolver.resolve(extraction([]), mapping, @received_at)
    end

    test "two groups in one message are two results", %{mapping: mapping} do
      assert [{:ok, %{campus: %{cm_id: 518}}}, {:ok, %{campus: %{cm_id: 94}}}] =
               Resolver.resolve(
                 extraction([
                   group(%{
                     "group" => "CJ 518",
                     "roles" => %{"joven" => 6, "lider" => 2},
                     "total" => 8
                   }),
                   group(%{
                     "group" => "CJ 94",
                     "roles" => %{"joven" => 2, "lider" => 2},
                     "total" => 4
                   })
                 ]),
                 mapping,
                 @received_at
               )
    end

    test "a correction only touches the categories it mentions", %{mapping: mapping, ids: ids} do
      # «Perdón, en CJ 518 eran 7 jóvenes»
      assert [{:ok, %{values: values, correction?: true}}] =
               Resolver.resolve(
                 extraction([group(%{"roles" => %{"joven" => 7}})], %{"is_correction" => true}),
                 mapping,
                 @received_at,
                 [],
                 fn _ -> ~D[2026-11-20] end
               )

      assert values == %{ids.jovenes => 7}
    end

    test "a correction without a date takes the date of the last published report", %{
      mapping: mapping
    } do
      assert [{:ok, %{date: ~D[2026-11-18]}}] =
               Resolver.resolve(
                 extraction([group(%{"roles" => %{"joven" => 7}})], %{"is_correction" => true}),
                 mapping,
                 @received_at,
                 [],
                 fn 518 -> ~D[2026-11-18] end
               )
    end

    test "a correction with no previous report goes to review", %{mapping: mapping} do
      assert [{:needs_review, %{reasons: [:no_prior_report]}}] =
               Resolver.resolve(
                 extraction([group(%{"roles" => %{"joven" => 7}})], %{"is_correction" => true}),
                 mapping,
                 @received_at
               )
    end
  end
end
