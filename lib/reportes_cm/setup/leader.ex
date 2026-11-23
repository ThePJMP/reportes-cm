defmodule ReportesCm.Setup.Leader do
  @moduledoc """
  Persona que le escribe al bot por privado. Quien llega por primera vez queda
  `:pending`; el admin la autoriza con un clic. `chat_id` es el id que manda
  WAHA (`@c.us` o `@lid`), sin interpretarlo.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "leaders"
    repo ReportesCm.Repo
  end

  actions do
    defaults [:read, :destroy]

    # No pisa el estado de quien ya existe (upsert sin campos): solo la crea si falta.
    create :request do
      accept [:organization_id, :chat_id, :name, :phone]
      upsert? true
      upsert_identity :unique_chat
      upsert_fields []
    end

    update :authorize do
      change set_attribute(:status, :authorized)
    end

    update :edit do
      accept [:name, :notes, :campus_id]
    end

    update :revoke do
      change set_attribute(:status, :revoked)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :chat_id, :string, allow_nil?: false, public?: true
    attribute :name, :string, public?: true
    attribute :notes, :string, public?: true
    attribute :phone, :string, public?: true

    attribute :status, :atom,
      constraints: [one_of: [:pending, :authorized, :revoked]],
      allow_nil?: false,
      default: :pending,
      public?: true

    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
    # Campus por defecto: se usa cuando el mensaje no nombra grupo.
    belongs_to :campus, ReportesCm.Setup.Campus
  end

  identities do
    identity :unique_chat, [:organization_id, :chat_id]
  end
end
