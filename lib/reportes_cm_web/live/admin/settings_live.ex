defmodule ReportesCmWeb.Admin.SettingsLive do
  @moduledoc "Installation settings (admin only): Anthropic key and model. The key is write-only."
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_demo_readonly}

  alias ReportesCm.AI.Anthropic
  alias ReportesCm.Assistant.Budget
  alias ReportesCm.Setup.Settings

  @impl true
  def mount(_params, _session, socket), do: {:ok, load(socket)}

  @impl true
  def handle_event("save", %{"settings" => params}, socket) do
    case Settings.save(
           Map.take(params, [
             "anthropic_api_key",
             "anthropic_model",
             "global_monthly_tokens",
             "user_daily_questions"
           ]),
           socket.assigns.current_user
         ) do
      {:ok, _} ->
        {:noreply, socket |> load() |> put_flash(:info, gettext("Settings saved"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save: check the model"))}
    end
  end

  # The key is never sent to the browser: only whether it exists and its last 4 characters.
  defp load(socket) do
    demo? = ReportesCm.Demo.Mode.enabled?()
    # Demo: the stored key is never read, not even its last characters.
    row = if demo?, do: nil, else: Settings.current()

    socket
    |> assign(:demo?, demo?)
    |> assign(:key_hint, key_hint(row && row.anthropic_api_key))
    |> assign(:models, Anthropic.supported_models())
    |> assign(
      :form,
      to_form(
        %{
          "anthropic_model" => (row && row.anthropic_model) || Anthropic.model(),
          "global_monthly_tokens" => Budget.config(:global_monthly_tokens),
          "user_daily_questions" => Budget.config(:user_daily_questions)
        },
        as: :settings
      )
    )
  end

  defp key_hint(nil), do: nil
  defp key_hint(key), do: "…" <> String.slice(key, -4, 4)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      active={:settings}
      counts={assigns[:nav_counts] || %{}}
      title={gettext("AI and limits")}
      subtitle={gettext("The assistant's API key, model and usage limits.")}
    >
      <div class="space-y-4 rounded-xl border border-base-300 bg-base-100 p-5">
        <Layouts.read_only_notice
          :if={@demo?}
          text={
            gettext(
              "The API key, model and usage limits are shown for reference and cannot be changed here."
            )
          }
        />
        <p id="key-status" class="text-sm text-base-content/70">
          <%= if @demo? do %>
            {gettext("Key configured (hidden in the demo)")}
          <% else %>
            <%= if @key_hint do %>
              {gettext("Key configured (%{hint})", hint: @key_hint)}
            <% else %>
              {gettext("No key configured yet")}
            <% end %>
          <% end %>
        </p>

        <.form for={@form} id="settings-form" phx-submit="save" class="space-y-4">
          <fieldset disabled={@demo?} class="contents">
            <.input
              field={@form[:anthropic_api_key]}
              type="password"
              label={gettext("API key (leave blank to keep the current one)")}
              autocomplete="off"
              value=""
            />
            <.input
              field={@form[:anthropic_model]}
              type="select"
              label={gettext("Model")}
              options={@models}
            />
            <.input
              field={@form[:global_monthly_tokens]}
              type="number"
              min="1"
              label={gettext("Assistant: monthly token limit (empty = assistant off)")}
            />
            <.input
              field={@form[:user_daily_questions]}
              type="number"
              min="1"
              label={gettext("Assistant: questions per user per day")}
            />
            <button id="save-settings" type="submit" class="btn btn-primary">{gettext("Save")}</button>
          </fieldset>
        </.form>
      </div>
    </Layouts.app>
    """
  end
end
