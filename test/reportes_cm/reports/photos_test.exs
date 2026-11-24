defmodule ReportesCm.Reports.PhotosTest do
  @moduledoc """
  Fotos por privado: `StorePhoto` las baja de WAHA y las guarda; `ForwardPhotos` las
  reenvía al grupo cuando hay un reporte publicado del mismo chat en la ventana.
  """
  use ReportesCm.DataCase, async: false
  use Oban.Testing, repo: ReportesCm.Repo
  require Ash.Query

  import ReportesCm.SetupFixtures

  alias ReportesCm.Reports.{Report, ReportPhoto, ReportRecord}
  alias ReportesCm.Reports.Workers.{ForwardPhotos, StorePhoto}
  alias ReportesCm.Storage
  alias ReportesCm.WhatsApp.Waha

  @chat "5219981234567@c.us"
  @at ~U[2026-11-18 21:54:00Z]

  setup do
    Req.Test.set_req_test_to_shared()
    on_exit(&Req.Test.set_req_test_to_private/0)

    test_pid = self()

    Req.Test.stub(Waha, fn conn ->
      case conn.method do
        "GET" ->
          Plug.Conn.send_resp(conn, 200, "BYTES-DE-FOTO")

        "POST" ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_pid, {:waha, conn.request_path, Jason.decode!(body)})
          Req.Test.json(conn, %{"id" => "ok"})
      end
    end)

    %{org: demo_network!()}
  end

  defp store!(org, message_id, received_at \\ @at) do
    perform_job(StorePhoto, %{
      "org_id" => org.id,
      "message_id" => message_id,
      "chat_id" => @chat,
      "url" => "http://localhost:3000/api/files/#{message_id}.jpg",
      "mimetype" => "image/jpeg",
      "received_at" => DateTime.to_iso8601(received_at)
    })
  end

  defp posted_report!(org, received_at \\ @at) do
    report =
      Report
      |> Ash.Changeset.for_create(:receive, %{
        organization_id: org.id,
        message_id: "r-#{System.unique_integer([:positive])}",
        chat_id: @chat,
        text: "SG 518",
        received_at: received_at
      })
      |> Ash.create!(authorize?: false)
      |> Ash.update!(%{status: :posted}, authorize?: false)

    Ash.create!(
      ReportRecord,
      %{
        report_id: report.id,
        campus_cm_id: 518,
        category_cm_id: 1,
        date: ~D[2026-11-18],
        value: 3
      },
      authorize?: false
    )

    report
  end

  defp photo(org),
    do:
      ReportPhoto
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read_one!(authorize?: false)

  test "StorePhoto baja la foto, la guarda y encola el reenvío; repetida no duplica", %{org: org} do
    assert :ok = store!(org, "m1")
    assert %{storage_key: key, mimetype: "image/jpeg", forwarded_at: nil} = photo(org)
    assert {:ok, "BYTES-DE-FOTO"} = Storage.get(key)
    assert_enqueued(worker: ForwardPhotos, args: %{org_id: org.id, chat_id: @chat})

    assert :ok = store!(org, "m1")
    assert [_] = Ash.read!(ReportPhoto, authorize?: false)
  end

  test "reenvía al grupo con el campus cuando hay reporte publicado en la ventana", %{org: org} do
    posted_report!(org)
    store!(org, "m1", DateTime.add(@at, 5 * 60))

    assert :ok = perform_job(ForwardPhotos, %{"org_id" => org.id, "chat_id" => @chat})

    assert_received {:waha, "/api/sendImage",
                     %{"chatId" => group, "caption" => caption, "file" => file}}

    assert group == org.report_chat_id
    assert caption =~ "518"
    assert Base.decode64!(file["data"]) == "BYTES-DE-FOTO"
    assert %{forwarded_at: %DateTime{}} = photo(org)

    # Ya reenviada: no se manda otra vez.
    assert :ok = perform_job(ForwardPhotos, %{"org_id" => org.id, "chat_id" => @chat})
    refute_received {:waha, "/api/sendImage", _}
  end

  test "sin reporte publicado, o fuera de la ventana, la foto espera", %{org: org} do
    store!(org, "m1")
    assert :ok = perform_job(ForwardPhotos, %{"org_id" => org.id, "chat_id" => @chat})
    assert %{forwarded_at: nil} = photo(org)

    posted_report!(org, DateTime.add(@at, -2 * 3600))
    assert :ok = perform_job(ForwardPhotos, %{"org_id" => org.id, "chat_id" => @chat})
    assert %{forwarded_at: nil} = photo(org)
    refute_received {:waha, "/api/sendImage", _}
  end

  test "si el reporte se publica después, la foto sale entonces", %{org: org} do
    store!(org, "m1")
    posted_report!(org)
    assert :ok = perform_job(ForwardPhotos, %{"org_id" => org.id, "chat_id" => @chat})
    assert_received {:waha, "/api/sendImage", _}
  end
end
