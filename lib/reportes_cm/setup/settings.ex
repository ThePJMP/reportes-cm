defmodule ReportesCm.Setup.Settings do
  @moduledoc """
  Ajustes de la instalación (una sola fila): llave y modelo de Anthropic.
  La llave va cifrada (AshCloak) y solo un administrador puede leerla o cambiarla;
  el código interno la lee con `authorize?: false` vía `current/0`.
  """
  use Ash.Resource,
    otp_app: :reportes_cm,
    domain: ReportesCm.Setup,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshCloak]

  alias ReportesCm.AI.Anthropic

  postgres do
    table "settings"
    repo ReportesCm.Repo
  end

  cloak do
    vault(ReportesCm.Vault)
    attributes([:anthropic_api_key])
    decrypt_by_default([:anthropic_api_key])
  end

  actions do
    defaults [:read]

    create :create do
      primary? true
      accept [:anthropic_api_key, :anthropic_model]
      change &__MODULE__.validate/2
    end

    update :update do
      primary? true
      require_atomic? false
      accept [:anthropic_api_key, :anthropic_model]
      change &__MODULE__.validate/2
    end
  end

  policies do
    policy always() do
      authorize_if expr(^actor(:admin) == true)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :anthropic_api_key, :string, sensitive?: true
    attribute :anthropic_model, :string, public?: true
    timestamps()
  end

  @doc false
  def validate(changeset, _ctx) do
    changeset
    |> Ash.Changeset.before_action(fn cs ->
      model = Ash.Changeset.get_attribute(cs, :anthropic_model)

      if is_nil(model) or model in Anthropic.supported_models(),
        do: cs,
        else: Ash.Changeset.add_error(cs, field: :anthropic_model, message: "modelo no soportado")
    end)
  end

  @doc "Fila actual (uso interno, sin autorización) o `nil`."
  def current do
    case Ash.read!(__MODULE__, authorize?: false) do
      [row | _] -> row
      [] -> nil
    end
  end

  @doc "Guarda los ajustes (crea o actualiza la única fila). Una llave vacía conserva la actual."
  def save(params, actor) do
    params =
      Map.reject(params, fn {k, v} ->
        k in [:anthropic_api_key, "anthropic_api_key"] and v in [nil, ""]
      end)

    case Ash.read!(__MODULE__, actor: actor) do
      [row | _] -> row |> Ash.Changeset.for_update(:update, params, actor: actor) |> Ash.update()
      [] -> __MODULE__ |> Ash.Changeset.for_create(:create, params, actor: actor) |> Ash.create()
    end
  end
end
