defmodule ReportesCm.Reports.Limits do
  @moduledoc """
  Topes antes de llamar a Claude (lo que gasta tokens). Solo cuentan los reportes que
  llegaron a Claude (`input_tokens > 0`); la plantilla reconocida es gratis. Ventana: 24 h.
  Configurable con `config :reportes_cm, #{inspect(__MODULE__)}, max_chars:, leader_daily:, org_daily_tokens:`.
  """
  import Ecto.Query

  @defaults [max_chars: 2000, leader_daily: 20, org_daily_tokens: 500_000]

  @doc "→ `:ok` | `{:error, :too_long | :leader_cap | :budget}`."
  def check(%{organization_id: org_id, chat_id: chat_id, text: text}) do
    cond do
      String.length(text) > cfg(:max_chars) -> {:error, :too_long}
      leader_count(org_id, chat_id) >= cfg(:leader_daily) -> {:error, :leader_cap}
      org_tokens(org_id) >= cfg(:org_daily_tokens) -> {:error, :budget}
      true -> :ok
    end
  end

  defp cfg(key),
    do: Application.get_env(:reportes_cm, __MODULE__, [])[key] || @defaults[key]

  defp since, do: DateTime.add(DateTime.utc_now(), -86_400)

  defp leader_count(org_id, chat_id) do
    ReportesCm.Repo.one(
      from r in "reports",
        where:
          r.organization_id == type(^org_id, :binary_id) and r.chat_id == ^chat_id and
            r.input_tokens > 0 and r.inserted_at > ^since(),
        select: count()
    )
  end

  defp org_tokens(org_id) do
    # `sum` devuelve Decimal; comparado con un entero siempre sería «mayor».
    ReportesCm.Repo.one(
      from r in "reports",
        where: r.organization_id == type(^org_id, :binary_id) and r.inserted_at > ^since(),
        select: coalesce(sum(coalesce(r.input_tokens, 0) + coalesce(r.output_tokens, 0)), 0)
    )
    |> Decimal.to_integer()
  end
end
