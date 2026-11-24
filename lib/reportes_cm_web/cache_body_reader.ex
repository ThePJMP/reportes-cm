defmodule ReportesCmWeb.CacheBodyReader do
  @moduledoc "Guarda el cuerpo crudo del webhook de WAHA: la firma se calcula sobre esos bytes."

  def read_body(conn, opts) do
    {:ok, body, conn} = Plug.Conn.read_body(conn, opts)

    conn =
      if conn.request_path == "/webhooks/waha",
        do: Plug.Conn.assign(conn, :raw_body, body),
        else: conn

    {:ok, body, conn}
  end
end
