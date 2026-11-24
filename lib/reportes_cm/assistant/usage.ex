defmodule ReportesCm.Assistant.Usage do
  @moduledoc "Consumo del asistente por usuario y día (preguntas y tokens), base de los topes de `Budget`."
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Assistant,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "assistant_usage"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read]

    # Crea la fila del día si no existe; no toca los contadores de una existente.
    create :touch do
      primary? true
      accept [:user_id, :day]
      upsert? true
      upsert_identity :unique_user_day
      upsert_fields []
    end

    update :add do
      require_atomic? true
      argument :input_tokens, :integer, allow_nil?: false
      argument :output_tokens, :integer, allow_nil?: false
      change atomic_update(:questions, expr(questions + 1))
      change atomic_update(:input_tokens, expr(input_tokens + ^arg(:input_tokens)))
      change atomic_update(:output_tokens, expr(output_tokens + ^arg(:output_tokens)))
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :user_id, :uuid, allow_nil?: false, public?: true
    attribute :day, :date, allow_nil?: false, public?: true
    attribute :questions, :integer, allow_nil?: false, default: 0
    attribute :input_tokens, :integer, allow_nil?: false, default: 0
    attribute :output_tokens, :integer, allow_nil?: false, default: 0
  end

  identities do
    identity :unique_user_day, [:user_id, :day]
  end
end
