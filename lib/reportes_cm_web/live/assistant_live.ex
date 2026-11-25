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
  def handle_event("new_conversation", _params, socket) do
    user = socket.assigns.current_user

    user.id
    |> Assistant.recent_messages!(100_000, authorize?: false)
    |> Enum.each(&Assistant.delete_message!(&1, authorize?: false))

    {:noreply, socket |> assign(history: [], error: nil) |> stream(:messages, [], reset: true)}
  end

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

  defp error_text(:global_monthly),
    do: gettext("The assistant has reached its monthly usage limit.")

  defp error_text(:iteration_cap),
    do: gettext("The question needed too many steps. Try a more specific one.")

  defp error_text({:anthropic, :no_api_key}), do: gettext("The assistant isn't configured yet.")
  defp error_text(_), do: gettext("I couldn't answer right now. Please try again in a moment.")

  # Minimal markdown: paragraphs (bold, `code`, "- " bullets), pipe tables and ```chart blocks
  # ("Label | number" per line, drawn as bars). Built from escaped HEEx parts, never raw HTML,
  # because the answer can echo third-party report text.
  defp blocks(content), do: content |> String.split("\n") |> parse([])

  defp parse([], acc), do: Enum.reverse(acc)

  defp parse(["```chart" <> _ | rest], acc) do
    {body, rest} = Enum.split_while(rest, &(String.trim(&1) != "```"))
    parse(Enum.drop(rest, 1), [{:chart, chart_rows(body)} | acc])
  end

  defp parse([line | rest] = all, acc) do
    cond do
      table_row?(line) ->
        {rows, rest} = Enum.split_while(all, &table_row?/1)
        {head, body} = rows |> Enum.reject(&separator?/1) |> Enum.map(&cells/1) |> split_head()
        parse(rest, [{:table, head, body} | acc])

      String.trim(line) == "" ->
        parse(rest, acc)

      true ->
        parse(rest, [{:line, line_parts(line)} | acc])
    end
  end

  defp split_head([head | body]), do: {head, body}

  defp table_row?(line), do: String.starts_with?(String.trim(line), "|")
  defp separator?(line), do: String.match?(line, ~r/^[\s|:-]*-[\s|:-]*$/)

  defp cells(line) do
    line
    |> String.trim()
    |> String.trim("|")
    |> String.split("|")
    |> Enum.map(&inline(String.trim(&1)))
  end

  defp chart_rows(body) do
    for line <- body,
        [label, v] <- [String.split(line, "|", parts: 2)],
        {n, _} <- [v |> String.replace(",", "") |> String.trim() |> Float.parse()] do
      {String.trim(label), n}
    end
  end

  defp bar_pct(n, rows) do
    max = rows |> Enum.map(&elem(&1, 1)) |> Enum.max()
    if max > 0, do: max(n, 0) / max * 100, else: 0
  end

  defp fmt(n) when n == trunc(n), do: Integer.to_string(trunc(n))
  defp fmt(n), do: Float.to_string(n)

  defp line_parts(line) do
    {bullet?, text} =
      case Regex.run(~r/^\s*[-*]\s+(.*)$/, line) do
        [_, rest] -> {true, rest}
        nil -> {false, String.trim(line)}
      end

    %{bullet?: bullet?, parts: inline(text)}
  end

  defp inline(text) do
    for chunk <- Regex.split(~r/\*\*.+?\*\*|`.+?`/, text, include_captures: true),
        chunk != "" do
      cond do
        String.match?(chunk, ~r/^\*\*.+\*\*$/) -> {:bold, String.slice(chunk, 2..-3//1)}
        String.match?(chunk, ~r/^`.+`$/) -> {:code, String.slice(chunk, 1..-2//1)}
        true -> {:text, chunk}
      end
    end
  end

  attr :parts, :list, required: true

  defp inline_parts(assigns) do
    ~H"""
    <%= for part <- @parts do %>
      <%= case part do %>
        <% {:bold, t} -> %>
          <strong>{t}</strong>
        <% {:code, t} -> %>
          <code class="rounded bg-base-200 px-1 text-xs">{t}</code>
        <% {:text, t} -> %>
          {t}
      <% end %>
    <% end %>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      active={:assistant}
      admin={ReportesCm.Accounts.admin?(@current_user)}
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
            <%= for block <- blocks(m.content) do %>
              <%= case block do %>
                <% {:line, line} -> %>
                  <p class={line.bullet? && "pl-4 -indent-3"}>
                    <span :if={line.bullet?}>• </span>
                    <.inline_parts parts={line.parts} />
                  </p>
                <% {:table, head, body} -> %>
                  <div class="overflow-x-auto rounded-lg border border-base-300">
                    <table class="w-full text-left text-xs">
                      <thead class="bg-base-200 text-base-content/70">
                        <tr>
                          <th :for={h <- head} class="px-3 py-2 font-semibold">
                            <.inline_parts parts={h} />
                          </th>
                        </tr>
                      </thead>
                      <tbody class="divide-y divide-base-300">
                        <tr :for={row <- body}>
                          <td :for={c <- row} class="px-3 py-2 tabular-nums">
                            <.inline_parts parts={c} />
                          </td>
                        </tr>
                      </tbody>
                    </table>
                  </div>
                <% {:chart, rows} when rows != [] -> %>
                  <div class="space-y-1.5 rounded-lg border border-base-300 p-3">
                    <div :for={{label, n} <- rows} class="flex items-center gap-2 text-xs">
                      <span class="w-28 shrink-0 truncate" title={label}>{label}</span>
                      <div class="h-3 flex-1 rounded bg-base-200">
                        <div class="h-3 rounded bg-primary" style={"width: #{bar_pct(n, rows)}%"}>
                        </div>
                      </div>
                      <span class="w-14 shrink-0 text-right tabular-nums">{fmt(n)}</span>
                    </div>
                  </div>
                <% _ -> %>
              <% end %>
            <% end %>
          <% end %>
        </div>
      </div>

      <div
        :if={@history == [] and not @pending?}
        id="suggested-questions"
        class="flex flex-wrap gap-2"
      >
        <button
          :for={{q, i} <- Enum.with_index(suggestions())}
          id={"suggested-question-#{i}"}
          type="button"
          phx-click="ask"
          phx-value-question={q}
          class="btn btn-sm btn-outline rounded-full"
        >
          {q}
        </button>
      </div>

      <div
        :if={@pending?}
        id="assistant-pending"
        role="status"
        class="max-w-[85%] rounded-2xl border border-base-300 bg-base-100 px-4 py-2.5 text-sm"
      >
        <span class="skeleton skeleton-text">{gettext("Thinking…")}</span>
      </div>
      <p
        :if={@error}
        id="assistant-error"
        role="alert"
        class="rounded-lg bg-error/10 px-3 py-2 text-sm text-error"
      >
        {@error}
      </p>

      <button
        :if={@history != [] and not @pending?}
        id="assistant-new"
        type="button"
        phx-click="new_conversation"
        data-confirm={gettext("Delete this conversation and start a new one?")}
        class="btn btn-ghost btn-sm"
      >
        <.icon name="hero-plus" class="size-4" /> {gettext("New conversation")}
      </button>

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

  # Asked in the interface language: the assistant answers in the language of the question.
  defp suggestions do
    [
      gettext("How are my campuses doing this week?"),
      gettext("Which campuses dropped the most this month?"),
      gettext("Which campuses have not reported this week?")
    ]
  end
end
