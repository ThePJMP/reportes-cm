defmodule ReportesCm.Setup.Settings do
  @moduledoc """
  Installation settings (a single row): Anthropic key and model.
  The key is encrypted (AshCloak) and only an administrator can read or change it;
  internal code reads it with `authorize?: false` via `current/0`.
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
      accept [:anthropic_api_key, :anthropic_model, :global_monthly_tokens, :user_daily_questions]
      change &__MODULE__.validate/2
    end

    update :update do
      primary? true
      require_atomic? false
      accept [:anthropic_api_key, :anthropic_model, :global_monthly_tokens, :user_daily_questions]
      change &__MODULE__.validate/2
    end
  end

  policies do
    policy always() do
      authorize_if expr(^actor(:role) == :admin)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :anthropic_api_key, :string, sensitive?: true
    attribute :anthropic_model, :string, public?: true
    attribute :global_monthly_tokens, :integer, public?: true, constraints: [min: 1]
    attribute :user_daily_questions, :integer, public?: true, constraints: [min: 1]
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

  @doc "Current row (internal use, unauthorized) or `nil`."
  def current do
    case Ash.read!(__MODULE__, authorize?: false) do
      [row | _] -> row
      [] -> nil
    end
  end

  @doc "Saves the settings (creates or updates the single row). A blank key keeps the current one."
  def save(params, actor) do
    params =
      Map.reject(params, fn {k, v} ->
        k in [:anthropic_api_key, "anthropic_api_key"] and v in [nil, ""]
      end)
      |> Map.new(fn {k, v} -> {k, if(v == "", do: nil, else: v)} end)

    case Ash.read!(__MODULE__, actor: actor) do
      [row | _] -> row |> Ash.Changeset.for_update(:update, params, actor: actor) |> Ash.update()
      [] -> __MODULE__ |> Ash.Changeset.for_create(:create, params, actor: actor) |> Ash.create()
    end
  end
end
