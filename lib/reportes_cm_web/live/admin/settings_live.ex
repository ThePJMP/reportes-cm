defmodule ReportesCmWeb.Admin.SettingsLive do
  @moduledoc "Ajustes de la instalación (solo admin): llave y modelo de Anthropic. La llave es write-only."
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_admin_required}

  alias ReportesCm.AI.Anthropic
  alias ReportesCm.Setup.Settings

  @impl true
  def mount(_params, _session, socket), do: {:ok, load(socket)}

  @impl true
  def handle_event("save", %{"settings" => params}, socket) do
    case Settings.save(
           Map.take(params, ["anthropic_api_key", "anthropic_model"]),
           socket.assigns.current_user
         ) do
      {:ok, _} ->
        {:noreply, socket |> load() |> put_flash(:info, "Ajustes guardados")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo guardar: revisa el modelo")}
    end
  end

  # La llave nunca se manda al navegador: solo si existe y sus últimos 4 caracteres.
  defp load(socket) do
    row = Settings.current()

    socket
    |> assign(:key_hint, key_hint(row && row.anthropic_api_key))
    |> assign(:models, Anthropic.supported_models())
    |> assign(
      :form,
      to_form(%{"anthropic_model" => (row && row.anthropic_model) || Anthropic.model()},
        as: :settings
      )
    )
  end

  defp key_hint(nil), do: nil
  defp key_hint(key), do: "…" <> String.slice(key, -4, 4)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} active={:settings} counts={assigns[:nav_counts] || %{}}>
      <div class="">
        <h1 class="text-2xl font-semibold mb-6">Ajustes de Anthropic</h1>

        <p id="key-status" class="mb-4 text-sm">
          <%= if @key_hint do %>
            Llave configurada ({@key_hint})
          <% else %>
            Aún no hay llave configurada
          <% end %>
        </p>

        <.form for={@form} id="settings-form" phx-submit="save" class="space-y-4">
          <.input
            field={@form[:anthropic_api_key]}
            type="password"
            label="Llave de API (déjala vacía para conservar la actual)"
            autocomplete="off"
            value=""
          />
          <.input
            field={@form[:anthropic_model]}
            type="select"
            label="Modelo"
            options={@models}
          />
          <button id="save-settings" type="submit" class="btn btn-primary">Guardar</button>
        </.form>
      </div>
    </Layouts.app>
    """
  end
end
