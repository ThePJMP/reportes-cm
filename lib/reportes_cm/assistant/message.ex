defmodule ReportesCm.Assistant.Message do
  @moduledoc "Assistant chat history: one continuous thread per user."
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Assistant,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "assistant_messages"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read, :destroy]

    create :add do
      primary? true
      accept [:user_id, :role, :content]
    end

    read :recent do
      argument :user_id, :uuid, allow_nil?: false
      argument :limit, :integer, allow_nil?: false, default: 50
      filter expr(user_id == ^arg(:user_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
      prepare fn query, _ -> Ash.Query.limit(query, query.arguments.limit) end
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :user_id, :uuid, allow_nil?: false, public?: true

    attribute :role, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:user, :assistant]]

    attribute :content, :string, allow_nil?: false, public?: true
    create_timestamp :inserted_at
  end
end
