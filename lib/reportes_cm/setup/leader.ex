defmodule ReportesCm.Setup.Leader do
  @moduledoc """
  Persona que le escribe al bot por privado. Quien llega por primera vez queda
  `:pending`; el admin la autoriza con un clic. Una persona puede tener varios
  `chat_ids` (los que manda WAHA: `@c.us` o `@lid`, sin interpretarlos) y varios
  `phones`, p. ej. si cambia de número o llega por las dos vías.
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

    create :request do
      accept [:organization_id, :chat_ids, :name, :phones]
    end

    # Agrega ids/teléfonos sin quitar los que ya tiene (el que llama manda la unión).
    update :attach_ids do
      accept [:chat_ids, :phones]
    end

    update :request_campuses do
      accept [:requested_campus_ids]
    end

    update :authorize do
      change set_attribute(:status, :authorized)
    end

    update :edit do
      accept [:name, :notes, :campus_ids]
    end

    update :revoke do
      change set_attribute(:status, :revoked)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :chat_ids, {:array, :string}, allow_nil?: false, default: [], public?: true
    attribute :name, :string, public?: true
    attribute :notes, :string, public?: true
    attribute :phones, {:array, :string}, allow_nil?: false, default: [], public?: true

    # Campus (ids de `campuses`) con los que puede reportar. Reemplaza a `campus_id`, que ya no se usa.
    attribute :campus_ids, {:array, :uuid}, allow_nil?: false, default: [], public?: true

    # Lo que el líder dijo al escribir por primera vez; el admin lo confirma al autorizar.
    attribute :requested_campus_ids, {:array, :uuid},
      allow_nil?: false,
      default: [],
      public?: true

    attribute :status, :atom,
      constraints: [one_of: [:pending, :authorized, :revoked]],
      allow_nil?: false,
      default: :pending,
      public?: true

    timestamps()
  end

  relationships do
    belongs_to :organization, ReportesCm.Setup.Organization, allow_nil?: false
    # En desuso: ver `campus_ids`. Se quita en una migración posterior.
    belongs_to :campus, ReportesCm.Setup.Campus
  end
end
