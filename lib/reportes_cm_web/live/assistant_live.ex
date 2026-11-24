defmodule ReportesCmWeb.AssistantLive do
  @moduledoc "Metrics assistant chat for admins and pastors. History persists per user."
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_user_required}

  alias ReportesCm.Assistant

  # Messages shown on open and sent to the model as context.
  @history 50
  @context 12

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    messages =
      user.id |> Assistant.recent_messages!(@history, authorize?: false) |> Enum.reverse()

    {:ok,
     socket
     |> assign(history: messages, pending?: false, error: nil, form: to_form(%{"question" => ""}))
     |> stream(:messages, messages)}
  end

  @impl true
  def handle_event("ask", %{"question" => q}, socket) do
    q = String.trim(q)

    if q == "" or socket.assigns.pending? do
      {:noreply, socket}
    else
      user = socket.assigns.current_user

      msg =
        Assistant.add_message!(%{user_id: user.id, role: :user, content: q}, authorize?: false)

      history = socket.assigns.history ++ [msg]

      context =
        history |> Enum.take(-@context) |> Enum.map(&%{role: &1.role, content: &1.content})

      ask = Application.get_env(:reportes_cm, :assistant_ask, &Assistant.Agent.ask/2)

      {:noreply,
       socket
       |> assign(history: history, pending?: true, error: nil, form: to_form(%{"question" => ""}))
       |> stream_insert(:messages, msg)
       |> start_async(:ask, fn -> ask.(user, context) end)}
    end
  end

  @impl true
  def handle_async(:ask, {:ok, {:ok, %{answer: answer}}}, socket) do
    user = socket.assigns.current_user

    msg =
      Assistant.add_message!(%{user_id: user.id, role: :assistant, content: answer || ""},
        authorize?: false
      )

    {:noreply,
     socket
     |> assign(history: socket.assigns.history ++ [msg], pending?: false)
     |> stream_insert(:messages, msg)}
  end

  def handle_async(:ask, {:ok, {:error, reason}}, socket),
    do: {:noreply, assign(socket, pending?: false, error: error_text(reason))}

  def handle_async(:ask, {:exit, _}, socket),
    do: {:noreply, assign(socket, pending?: false, error: error_text(:crash))}

  defp error_text(:user_daily),
    do: gettext("You've reached today's question limit. Come back tomorrow.")

  defp error_text(:disabled),
    do: gettext("The assistant is turned off. An administrator can enable it in Settings.")

  defp error_text(:global_monthly),
    do: gettext("The assistant has reached its monthly usage limit.")

  defp error_text(:iteration_cap),
    do: gettext("The question needed too many steps. Try a more specific one.")

  defp error_text({:anthropic, :no_api_key}), do: gettext("The assistant isn't configured yet.")
  defp error_text(_), do: gettext("I couldn't answer right now. Please try again in a moment.")

  # Minimal markdown (bold, `code`, "- " bullets). Built from escaped HEEx parts, never raw HTML,
  # because the answer can echo third-party report text.
  defp lines(content) do
    for line <- String.split(content, "\n"), String.trim(line) != "" do
      {bullet?, text} =
        case Regex.run(~r/^\s*[-*]\s+(.*)$/, line) do
          [_, rest] -> {true, rest}
          nil -> {false, String.trim(line)}
        end

      parts =
        for chunk <- Regex.split(~r/\*\*.+?\*\*|`.+?`/, text, include_captures: true),
            chunk != "" do
          cond do
            String.match?(chunk, ~r/^\*\*.+\*\*$/) -> {:bold, String.slice(chunk, 2..-3//1)}
            String.match?(chunk, ~r/^`.+`$/) -> {:code, String.slice(chunk, 1..-2//1)}
            true -> {:text, chunk}
          end
        end

      %{bullet?: bullet?, parts: parts}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      active={:assistant}
      admin={@current_user.admin}
      title={gettext("Assistant")}
      subtitle={gettext("Ask about your campuses' metrics")}
    >
      <div
        id="messages"
        phx-update="stream"
        class="space-y-3"
      >
        <div id="messages-empty" class="hidden text-sm text-base-content/60 only:block">
          {gettext("No messages yet. Try: \"How are my campuses doing this week?\"")}
        </div>
        <div
          :for={{id, m} <- @streams.messages}
          id={id}
          class={[
            "max-w-[85%] rounded-2xl px-4 py-2.5 text-sm",
            if(m.role == :user,
              do: "ml-auto whitespace-pre-wrap bg-primary text-primary-content",
              else: "space-y-1.5 border border-base-300 bg-base-100"
            )
          ]}
        >
          <%= if m.role == :user do %>
            {m.content}
          <% else %>
            <p :for={line <- lines(m.content)} class={line.bullet? && "pl-4 -indent-3"}>
              <span :if={line.bullet?}>• </span>
              <%= for part <- line.parts do %>
                <%= case part do %>
                  <% {:bold, t} -> %>
                    <strong>{t}</strong>
                  <% {:code, t} -> %>
                    <code class="rounded bg-base-200 px-1 text-xs">{t}</code>
                  <% {:text, t} -> %>
                    {t}
                <% end %>
              <% end %>
            </p>
          <% end %>
        </div>
      </div>

      <p :if={@pending?} id="assistant-pending" class="text-sm text-base-content/60">
        {gettext("Thinking…")}
      </p>
      <p
        :if={@error}
        id="assistant-error"
        role="alert"
        class="rounded-lg bg-error/10 px-3 py-2 text-sm text-error"
      >
        {@error}
      </p>

      <.form for={@form} id="assistant-form" phx-submit="ask" class="flex gap-2">
        <input
          type="text"
          name="question"
          id="assistant-question"
          value={@form[:question].value}
          placeholder={gettext("Type your question")}
          autocomplete="off"
          class="input input-bordered flex-1"
        />
        <button type="submit" id="assistant-send" class="btn btn-primary" disabled={@pending?}>
          {gettext("Send")}
        </button>
      </.form>
    </Layouts.app>
    """
  end
end
