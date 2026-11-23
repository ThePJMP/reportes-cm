defmodule ReportesCm.Reports.ReplyTest do
  @moduledoc """
  T7 — Lo que el bot contesta en el grupo. Puro.
  """
  use ExUnit.Case, async: true

  import ReportesCm.ReportFixtures

  alias ReportesCm.Reports.{Reply, Resolver}

  @received_at ~U[2026-11-21 03:30:00Z]

  defp resolve(n) do
    [result] = Resolver.resolve(report(n).extraction, red_neftali_mapping(), @received_at)
    result
  end

  test "a captured report shows the group, the day and every category with its total" do
    {:ok, resolution} = resolve(5)
    text = Reply.captured(resolution, red_neftali_mapping())

    assert text =~ "✅"
    assert text =~ "CJ 518"
    # El 20 nov 2026 es viernes (el test decía «jueves»: error de calendario).
    assert text =~ "viernes 20 de noviembre"
    assert text =~ "Líderes 2"
    assert text =~ "Jóvenes 6"
    assert text =~ "Invitados 3"
    assert text =~ "Total 11"
    # Las categorías en cero no ensucian el mensaje.
    refute text =~ "Supervisores"
  end

  test "a correction says what changed" do
    mapping = red_neftali_mapping()

    [{:ok, resolution}] =
      Resolver.resolve(
        %{
          "is_report" => true,
          "is_correction" => true,
          "groups" => [
            %{
              "group" => "CJ 518",
              "date" => nil,
              "roles" => %{"joven" => 7},
              "unknown_roles" => [],
              "total" => nil
            }
          ]
        },
        mapping,
        @received_at
      )

    text = Reply.captured(resolution, mapping)
    assert text =~ "✏️"
    assert text =~ "Jóvenes 7"
    refute text =~ "Total"
  end

  test "an unknown group asks to start with the group name" do
    text = Reply.needs_review(%{reasons: [:unknown_group], group: "Célula Nueva", campus: nil})

    assert text =~ "Célula Nueva"
    assert text =~ "nombre de tu grupo"
  end

  test "a total mismatch shows both numbers" do
    text =
      Reply.needs_review(%{
        reasons: [:total_mismatch],
        sum: 9,
        total: 10,
        campus: %{name: "CJ 518"},
        group: "CJ 518"
      })

    assert text =~ "9"
    assert text =~ "10"
    assert text =~ "CJ 518"
  end

  test "missing categories are named" do
    text =
      Reply.needs_review(%{
        reasons: [:missing_categories],
        missing: ["Invitados", "Supervisores"],
        campus: %{name: "CJ 518"},
        group: "CJ 518"
      })

    assert text =~ "Invitados"
    assert text =~ "Supervisores"
    assert text =~ "Total"
  end

  test "unknown roles tell the leader an admin will review it" do
    text =
      Reply.needs_review(%{
        reasons: [:unknown_role],
        unknown_roles: ["músico"],
        campus: %{name: "CJ 518"},
        group: "CJ 518"
      })

    assert text =~ "músico"
    assert text =~ "revis"
  end

  test "replies never include phone numbers" do
    text =
      Reply.needs_review(%{
        reasons: [:unknown_group],
        group: "Grupo de 5219981234567",
        campus: nil
      })

    refute text =~ "5219981234567"
  end
end
