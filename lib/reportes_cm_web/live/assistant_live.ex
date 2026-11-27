defmodule ReportesCmWeb.AssistantLive do
  @moduledoc "Metrics assistant chat for admins and pastors. History persists per user."
  use ReportesCmWeb, :live_view

  on_mount {ReportesCmWeb.LiveUserAuth, :live_user_required}

  alias ReportesCm.Assistant
  alias ReportesCm.Assistant.Budget

  # Messages shown on open and sent to the model as context.
  @history 50
  @context 12

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns.current_user

    messages =
      user.id |> Assistant.recent_messages!(@history, authorize?: false) |> Enum.reverse()

    {:ok,
     socket
     |> assign(
       history: messages,
       pending?: false,
       error: nil,
       demo?: ReportesCm.Demo.Mode.enabled?(),
       form: to_form(%{"question" => prefill(params)})
     )
     |> assign_budget()
     |> assign(:next, messages |> List.last() |> next_questions())
     |> stream(:messages, messages)}
  end

  # Demo notice data: the real limits, and whether the shared monthly budget is spent.
  defp assign_budget(%{assigns: %{demo?: true, current_user: user}} = socket) do
    assign(socket,
      daily_limit: Budget.config(:user_daily_questions),
      questions_left: Budget.questions_left(user),
      budget_exhausted?: Budget.check(user) == {:error, :global_monthly}
    )
  end

  defp assign_budget(socket), do: assign(socket, budget_exhausted?: false)

  # `/assistant?q=...` (suggested questions on the overview) pre-fills the box; it never sends.
  defp prefill(%{"q" => q}) when is_binary(q), do: String.slice(q, 0, 300)
  defp prefill(_), do: ""

  @impl true
  def handle_event("new_conversation", _params, socket) do
    user = socket.assigns.current_user

    user.id
    |> Assistant.recent_messages!(100_000, authorize?: false)
    |> Enum.each(&Assistant.delete_message!(&1, authorize?: false))

    {:noreply,
     socket
     |> assign(history: [], error: nil, next: [])
     |> stream(:messages, [], reset: true)}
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

      ask = Application.get_env(:reportes_cm, :assistant_ask, &Assistant.Agent.ask/3)

      # The locale lives in the process dictionary; the async closure runs in another process.
      language = Gettext.get_locale(ReportesCmWeb.Gettext)

      {:noreply,
       socket
       |> assign(
         history: history,
         pending?: true,
         error: nil,
         next: [],
         form: to_form(%{"question" => ""})
       )
       |> stream_insert(:messages, msg)
       |> start_async(:ask, fn -> ask.(user, context, language: language) end)}
    end
  end

  # Stops the in-flight question: no further tool-loop iterations are paid for. The question
  # still counts (daily limit, monthly tokens) or ask-and-cancel would dodge both. The unanswered
  # message is dropped and its text goes back to the input.
  def handle_event("cancel", _params, %{assigns: %{pending?: true}} = socket) do
    user = socket.assigns.current_user
    {msg, history} = List.pop_at(socket.assigns.history, -1)

    # shortcut: ~4 chars per token over the context sent, ignoring the system prompt and tool
    # results; no real usage exists once cancelled. Replace if cancels become frequent.
    chars = history |> Enum.take(-@context) |> Enum.map(&String.length(&1.content)) |> Enum.sum()
    Budget.record(user, div(chars + String.length(msg.content), 4), 0)
    Assistant.delete_message!(msg, authorize?: false)

    {:noreply,
     socket
     |> cancel_async(:ask)
     |> assign(history: history, pending?: false, form: to_form(%{"question" => msg.content}))
     |> stream_delete(:messages, msg)}
  end

  def handle_event("cancel", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:ask, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:ask, {:ok, {:ok, %{answer: answer}}}, socket) do
    user = socket.assigns.current_user

    msg =
      Assistant.add_message!(%{user_id: user.id, role: :assistant, content: answer || ""},
        authorize?: false
      )

    {:noreply,
     socket
     |> assign(
       history: socket.assigns.history ++ [msg],
       pending?: false,
       next: next_questions(msg)
     )
     |> stream_insert(:messages, msg)}
  end

  def handle_async(:ask, {:ok, {:error, reason}}, socket),
    do:
      {:noreply, socket |> assign(pending?: false, error: error_text(reason)) |> assign_budget()}

  def handle_async(:ask, {:exit, _}, socket),
    do: {:noreply, assign(socket, pending?: false, error: error_text(:crash))}

  defp error_text(:user_daily),
    do: gettext("You've reached today's question limit. Come back tomorrow.")

  defp error_text(:global_monthly) do
    if ReportesCm.Demo.Mode.enabled?(),
      do: demo_budget_text(),
      else: gettext("The assistant has reached its monthly usage limit.")
  end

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

  defp parse(["```stats" <> _ | rest], acc) do
    {body, rest} = Enum.split_while(rest, &(String.trim(&1) != "```"))
    parse(Enum.drop(rest, 1), [{:stats, stat_rows(body)} | acc])
  end

  defp parse(["```next" <> _ | rest], acc) do
    {body, rest} = Enum.split_while(rest, &(String.trim(&1) != "```"))
    parse(Enum.drop(rest, 1), [{:next, next_rows(body)} | acc])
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

  # "Label | value | note" per line (note optional), drawn as tiles. A value starting with "-" is
  # shown as a decrease.
  defp stat_rows(body) do
    for line <- body,
        [label, value | note] <- [line |> String.split("|", parts: 3) |> Enum.map(&String.trim/1)],
        value != "" do
      %{
        label: label,
        value: value,
        note: List.first(note),
        down?: String.starts_with?(value, "-")
      }
    end
  end

  # Suggested follow-ups, one question per line. Shown as chips under the last answer only,
  # never inside the message itself.
  defp next_rows(body) do
    body
    |> Enum.map(&(&1 |> String.trim() |> String.replace(~r/^[-*]\s+/, "")))
    |> Enum.reject(&(&1 == ""))
    |> Enum.take(3)
  end

  defp next_questions(%{role: :assistant, content: content}) when is_binary(content),
    do: for({:next, qs} <- blocks(content), q <- qs, do: q)

  defp next_questions(_), do: []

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

  @collapsed_rows 5

  attr :id, :string, required: true
  attr :head, :list, required: true
  attr :body, :list, required: true

  # White card like the stats tiles. Numeric columns are right-aligned, negatives red, "%"
  # columns get a bar, and rows past @collapsed_rows hide behind "Show all".
  defp answer_table(assigns) do
    kinds = col_kinds(assigns.head, assigns.body)
    maxes = for {:pct, i} <- Enum.with_index(kinds), do: {i, col_max(assigns.body, i)}
    {shown, extra} = Enum.split(assigns.body, @collapsed_rows)

    assigns =
      assign(assigns, kinds: kinds, maxes: Map.new(maxes), shown: shown, extra: extra)

    ~H"""
    <div id={@id} class="my-2 overflow-hidden rounded-xl border border-base-300 bg-base-100">
      <div class="overflow-x-auto">
        <table class="w-full text-left text-[13px]">
          <thead class="bg-base-200/60 text-xs text-base-content/70">
            <tr>
              <th
                :for={{h, k} <- Enum.zip(@head, @kinds)}
                class={["px-3.5 py-2 font-semibold", k != :text && "text-right"]}
              >
                <.inline_parts parts={h} />
              </th>
            </tr>
          </thead>
          <tbody class="divide-y divide-base-200">
            <.answer_row :for={row <- @shown} row={row} kinds={@kinds} maxes={@maxes} />
            <.answer_row
              :for={row <- @extra}
              row={row}
              kinds={@kinds}
              maxes={@maxes}
              class={"hidden #{@id}-extra"}
            />
          </tbody>
        </table>
      </div>
      <button
        :if={@extra != []}
        id={"#{@id}-toggle"}
        type="button"
        phx-click={
          Phoenix.LiveView.JS.toggle(to: ".#{@id}-extra", display: "table-row")
          |> Phoenix.LiveView.JS.toggle(to: "##{@id}-more")
          |> Phoenix.LiveView.JS.toggle(to: "##{@id}-less")
        }
        class="flex w-full justify-between border-t border-base-200 bg-base-200/60 px-3.5 py-2 text-xs font-semibold hover:bg-base-200"
      >
        <span id={"#{@id}-more"}>{gettext("Show all %{count} rows", count: length(@body))}</span>
        <span id={"#{@id}-less"} class="hidden">{gettext("Show fewer")}</span>
      </button>
    </div>
    """
  end

  attr :row, :list, required: true
  attr :kinds, :list, required: true
  attr :maxes, :map, required: true
  attr :class, :string, default: nil

  defp answer_row(assigns) do
    ~H"""
    <tr class={@class}>
      <td
        :for={{c, i} <- Enum.with_index(@row)}
        class={[
          "px-3.5 py-2 tabular-nums",
          kind(@kinds, i) != :text && "text-right",
          kind(@kinds, i) != :text && negative?(c) && "font-semibold text-error"
        ]}
      >
        <span :if={kind(@kinds, i) == :pct} class="inline-flex items-center justify-end gap-2">
          <span class="inline-block h-1.5 w-16 overflow-hidden rounded-full bg-base-200">
            <span
              class="block h-full rounded-full bg-error/40"
              style={"width: #{bar_width(c, @maxes[i])}%"}
            ></span>
          </span>
          <.inline_parts parts={c} />
        </span>
        <.inline_parts :if={kind(@kinds, i) != :pct} parts={c} />
      </td>
    </tr>
    """
  end

  # Rows longer than the header still render their extra cells, as plain text.
  defp kind(kinds, i), do: Enum.at(kinds, i, :text)

  defp text_of(parts), do: Enum.map_join(parts, fn {_, t} -> t end)

  defp num?(parts),
    do: Regex.match?(~r/^[-+]?\$?\d[\d,.]*\s*%?(\s*[A-Z]{3})?$/, text_of(parts))

  defp negative?(parts), do: parts |> text_of() |> String.starts_with?("-")

  # A column is numeric only if every cell is; "%" in its header makes it a bar column.
  defp col_kinds(head, body) do
    for {h, i} <- Enum.with_index(head) do
      cells = Enum.map(body, &Enum.at(&1, i, []))

      cond do
        cells == [] or not Enum.all?(cells, &num?/1) -> :text
        String.contains?(text_of(h), "%") -> :pct
        true -> :num
      end
    end
  end

  defp cell_number(parts) do
    case parts |> text_of() |> then(&Regex.run(~r/\d[\d,.]*/, &1)) do
      [n] -> n |> String.replace(",", "") |> Float.parse() |> elem(0) |> abs()
      _ -> 0.0
    end
  end

  defp col_max(body, i),
    do: body |> Enum.map(&cell_number(Enum.at(&1, i, []))) |> Enum.max(fn -> 0 end)

  defp bar_width(parts, max) when max > 0, do: Float.round(cell_number(parts) / max * 100, 1)
  defp bar_width(_, _), do: 0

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

  defp display_name(user), do: user.email |> to_string() |> String.split("@") |> hd()

  defp initial(user), do: user |> display_name() |> String.first()

  # d=404: users without a Gravatar get the initial instead of a stock silhouette.
  defp gravatar(user) do
    hash =
      :crypto.hash(:sha256, user.email |> to_string() |> String.trim() |> String.downcase())
      |> Base.encode16(case: :lower)

    "https://gravatar.com/avatar/#{hash}?s=72&d=404"
  end

  defp demo_budget_text,
    do:
      gettext(
        "The demo's AI usage limit has been reached. You can still explore ministry analytics, campuses, and historical trends."
      )

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      active={:assistant}
      admin={ReportesCm.Accounts.admin?(@current_user)}
      title={gettext("AI Assistant")}
      subtitle={gettext("Ask about your campuses' metrics")}
    >
      <div
        :if={@demo?}
        id="demo-ai-notice"
        class="mb-3 space-y-1 rounded-lg border border-[#ecd9a8] bg-[#faf0d9]/60 px-3.5 py-2.5 text-xs leading-relaxed text-[#6b4608]"
      >
        <p :if={@budget_exhausted?} id="demo-budget-exhausted" class="font-medium">
          {demo_budget_text()}
        </p>
        <p :if={not @budget_exhausted?} id="demo-usage-notice">
          {gettext(
            "Explore CM AIde for free. AI usage is limited per visitor to ensure fair access for everyone during the hackathon."
          )}
          <span id="demo-usage-limits" class="whitespace-nowrap font-medium">
            {gettext("%{left} of %{limit} questions left today.",
              left: @questions_left,
              limit: @daily_limit
            )}
          </span>
        </p>
        <p id="demo-privacy-notice">
          {gettext(
            "This demo uses synthetic ministry data to protect church privacy. Analytics are calculated from the demonstration dataset, and AIde generates responses dynamically using Anthropic Claude."
          )}
        </p>
      </div>

      <div
        id="messages"
        phx-update="stream"
        class="space-y-3"
      >
        <div id="messages-empty" class="hidden space-y-1.5 pb-2 pt-4 only:block">
          <h2 class="font-serif text-2xl font-medium tracking-tight sm:text-3xl">
            {gettext("What would you like to understand about your ministry?")}
          </h2>
          <p class="max-w-xl text-sm text-base-content/70">
            {gettext(
              "Explore your attendance, discover meaningful changes, and find opportunities for pastoral follow-up."
            )}
          </p>
        </div>
        <div
          :for={{id, m} <- @streams.messages}
          id={id}
          class={["chat", if(m.role == :user, do: "chat-end", else: "chat-start")]}
        >
          <div class={[
            "chat-image avatar avatar-placeholder",
            m.role == :assistant && "self-start"
          ]}>
            <div class={[
              "relative w-9 rounded-full",
              if(m.role == :user,
                do: "bg-neutral text-neutral-content",
                else: "bg-primary/10 text-primary"
              )
            ]}>
              <%= if m.role == :user do %>
                <span class="text-sm uppercase">{initial(@current_user)}</span>
                <img
                  src={gravatar(@current_user)}
                  alt=""
                  class="absolute inset-0 size-full rounded-full"
                  onerror="this.remove()"
                />
              <% else %>
                <.icon name="hero-sparkles" class="size-5" />
              <% end %>
            </div>
          </div>
          <div class="chat-header">
            {if m.role == :user, do: display_name(@current_user), else: gettext("AIde")}
            <time class="text-xs opacity-50">{Calendar.strftime(m.inserted_at, "%H:%M")}</time>
          </div>
          <div class={
            [
              "chat-bubble text-sm",
              # Opaque mix (not /alpha) so the tail, which inherits the bg, matches.
              m.role == :user &&
                "bg-base-content text-white",
              # Assistant replies sit on the page, not in a bubble; data lives in white cards.
              m.role == :assistant &&
                "w-full max-w-3xl space-y-1.5 bg-transparent p-0 font-serif text-[17px] leading-relaxed before:hidden"
            ]
          }>
            <%= if m.role == :user do %>
              <span class="whitespace-pre-wrap">{m.content}</span>
            <% else %>
              <%= for {block, bi} <- Enum.with_index(blocks(m.content)) do %>
                <%= case block do %>
                  <% {:line, line} -> %>
                    <p class={line.bullet? && "pl-4 -indent-3"}>
                      <span :if={line.bullet?}>• </span>
                      <.inline_parts parts={line.parts} />
                    </p>
                  <% {:table, head, body} -> %>
                    <.answer_table id={"#{id}-t#{bi}"} head={head} body={body} />
                  <% {:stats, tiles} when tiles != [] -> %>
                    <div class="grid grid-cols-[repeat(auto-fit,minmax(9rem,1fr))] gap-2 py-1">
                      <div
                        :for={t <- tiles}
                        class="rounded-xl border border-base-300 bg-base-100 px-3.5 py-3"
                      >
                        <div class="text-xs text-base-content/70">{t.label}</div>
                        <div class={[
                          "text-2xl font-bold tabular-nums tracking-tight",
                          t.down? && "text-error"
                        ]}>
                          {t.value}
                        </div>
                        <div :if={t.note} class="text-xs text-base-content/70">{t.note}</div>
                      </div>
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
      </div>

      <div :if={@next != [] and not @pending?} id="next-questions" class="flex flex-wrap gap-2 pl-12">
        <button
          :for={{q, i} <- Enum.with_index(@next)}
          id={"next-question-#{i}"}
          type="button"
          phx-click="ask"
          phx-value-question={q}
          class="rounded-full border border-base-300 bg-base-100 px-3.5 py-1.5 text-[13px] text-base-content/80 transition hover:border-primary hover:text-primary focus-visible:outline-2 focus-visible:outline-primary"
        >
          {q}
        </button>
      </div>

      <section :if={@history == [] and not @pending?} id="aide-welcome" class="flex items-start gap-3">
        <span class="flex size-9 shrink-0 items-center justify-center rounded-full bg-primary/10 text-primary">
          <.icon name="hero-sparkles" class="size-5" />
        </span>
        <div>
          <h2 class="font-serif text-xl font-medium tracking-tight">{gettext("Meet AIde")}</h2>
          <p class="mt-0.5 text-sm text-base-content/70">
            {gettext(
              "AIde is the AI-powered ministry assistant of CM AIde. Ask about attendance, trends and recent reports across your campuses."
            )}
          </p>
        </div>
      </section>

      <div
        :if={@history == [] and not @pending?}
        id="suggested-questions"
        class="grid gap-3 sm:grid-cols-2"
      >
        <button
          :for={{{icon, title, q}, i} <- Enum.with_index(suggestions())}
          id={"suggested-question-#{i}"}
          type="button"
          phx-click="ask"
          phx-value-question={q}
          class="group flex items-start gap-3 rounded-xl border border-base-300 bg-base-100 p-4 text-left transition hover:border-primary hover:shadow-sm focus-visible:outline-2 focus-visible:outline-primary"
        >
          <span class="flex size-9 shrink-0 items-center justify-center rounded-lg bg-primary/10 text-primary">
            <.icon name={icon} class="size-5" />
          </span>
          <span class="min-w-0">
            <span class="block text-sm font-semibold">{title}</span>
            <span class="mt-0.5 block text-[13px] leading-snug text-base-content/70">{q}</span>
          </span>
        </button>
      </div>

      <div :if={@pending?} id="assistant-pending" role="status" class="chat chat-start">
        <div class="chat-image avatar avatar-placeholder self-start">
          <div class="w-9 rounded-full bg-primary/10 text-primary">
            <.icon name="hero-sparkles" class="size-5" />
          </div>
        </div>
        <div class="chat-header">{gettext("AIde")}</div>
        <div
          class="chat-bubble flex items-center gap-1.5 bg-transparent p-0 before:hidden"
          aria-label={gettext("Thinking…")}
        >
          <span
            :for={delay <- ["0s", "0.15s", "0.3s"]}
            class="size-2 rounded-full bg-base-content/50 motion-safe:animate-dot"
            style={"animation-delay: #{delay}"}
          ></span>
        </div>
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

      <.form
        for={@form}
        id="assistant-form"
        phx-submit="ask"
        class="sticky bottom-[4.5rem] z-10 flex gap-2 bg-base-200/90 py-2 backdrop-blur lg:bottom-0"
      >
        <input
          type="text"
          name="question"
          id="assistant-question"
          value={@form[:question].value}
          placeholder={gettext("Type your question")}
          autocomplete="off"
          class="input input-bordered flex-1 rounded-full px-5"
        />
        <button
          :if={@pending?}
          type="button"
          id="assistant-cancel"
          phx-click="cancel"
          class="btn btn-neutral btn-circle"
          aria-label={gettext("Stop")}
        >
          <.icon name="hero-stop-solid" class="size-4" />
        </button>
        <button
          :if={not @pending?}
          type="submit"
          id="assistant-send"
          class="btn btn-primary btn-circle"
          aria-label={gettext("Send")}
        >
          <.icon name="hero-arrow-up" class="size-5" />
        </button>
      </.form>
    </Layouts.app>
    """
  end

  # Asked in the interface language. The assistant answers in the language the user writes in,
  # falling back to the organization language (see `Prompt`).
  defp suggestions do
    [
      {"hero-squares-2x2", gettext("Ministry overview"), gettext("How are my campuses doing?")},
      {"hero-heart", gettext("Pastoral follow-up"),
       gettext("Which campuses could benefit from pastoral follow-up?")},
      {"hero-chart-bar", gettext("Attendance trends"),
       gettext("How has attendance changed over the last 12 weeks?")},
      {"hero-sparkles", gettext("Celebrate progress"), gettext("What progress can we celebrate?")}
    ]
  end
end
