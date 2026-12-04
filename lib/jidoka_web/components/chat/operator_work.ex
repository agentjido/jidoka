defmodule JidokaWeb.Chat.OperatorWork do
  @moduledoc false
  use JidokaWeb, :html

  @starters [
    %{
      id: "release-notes",
      title: "Review release notes",
      detail: "Find release dates, owners, and missing details.",
      icon: "hero-document-check",
      text:
        "Create a Release Notes Reviewer Agent that identifies the release date and owner and points out missing details. Draft it for my approval."
    },
    %{
      id: "meeting-notes",
      title: "Summarize meeting notes",
      detail: "Extract decisions and next steps.",
      icon: "hero-clipboard-document-list",
      text:
        "Create a Jido Agent that turns my meeting notes into decisions and action items. Include the owner and due date when the notes give them. Draft it for my approval."
    },
    %{
      id: "triage",
      title: "Triage requests",
      detail: "Sort incoming requests by urgency.",
      icon: "hero-inbox-stack",
      text:
        "Create a Jido Agent that sorts incoming requests by urgency, explains each decision, and asks for missing information. Draft it for my approval."
    }
  ]

  @doc "Returns editable prompt text for one of the Operator Chat examples."
  def starter_text("create"), do: "Help me create a Jido Agent that "

  def starter_text(id) do
    Enum.find_value(@starters, fn starter -> if starter.id == id, do: starter.text end)
  end

  def welcome(assigns) do
    assigns = assign(assigns, :starters, @starters)

    ~H"""
    <section class="chat-operator-welcome" aria-labelledby="operator-welcome-title">
      <span class="chat-operator-welcome-mark">
        <.icon name="hero-sparkles" class="size-6" />
      </span>
      <h2 id="operator-welcome-title">What should your Agent do?</h2>
      <p>Describe a task or use an example. The Operator prepares a draft for your review.</p>
      <div class="chat-operator-starters">
        <button
          :for={starter <- @starters}
          id={"operator-starter-#{starter.id}"}
          type="button"
          phx-click="operator-starter"
          phx-value-starter={starter.id}
        >
          <.icon name={starter.icon} class="size-5" />
          <span><strong>{starter.title}</strong><small>{starter.detail}</small></span>
          <.icon name="hero-arrow-up-right" class="size-4 chat-starter-arrow" />
        </button>
      </div>
    </section>
    """
  end

  attr :mode, :atom, required: true
  attr :pending, :integer, required: true
  attr :has_work, :boolean, required: true

  def panel_control(assigns) do
    ~H"""
    <button
      :for={
        {screen, open} <- [
          {"wide", @mode == :open || (@mode == :auto && @has_work)},
          {"narrow", @mode == :open}
        ]
      }
      id={"operator-work-toggle-#{screen}"}
      type="button"
      class={["chat-work-toggle", "chat-work-toggle-#{screen}"]}
      aria-controls="operator-work"
      aria-expanded={to_string(open)}
      phx-click="show-operator-work"
      phx-value-open={to_string(!open)}
    >
      <.icon
        name={if(open && screen == "narrow", do: "hero-arrow-left", else: "hero-rectangle-stack")}
        class="size-4"
      />
      <span>{if(open && screen == "narrow", do: "Back to Chat", else: "Agent work")}</span>
      <span :if={@pending > 0 && !(open && screen == "narrow")} class="chat-work-count">
        {@pending}<span class="sr-only"> awaiting approval</span>
      </span>
    </button>
    """
  end

  attr :agents, :list, required: true

  def test_picker(assigns) do
    ~H"""
    <.form
      :let={form}
      for={to_form(%{"agent" => ""})}
      id="operator-test-picker"
      phx-submit="open-operator-test"
      class="chat-work-test-picker"
    >
      <.input
        field={form[:agent]}
        type="select"
        label="Agent to test"
        options={@agents}
        prompt="Select an Agent"
        required
      />
      <.button>Set up test</.button>
    </.form>
    """
  end

  attr :draft, :map, required: true
  attr :revision, :map, default: nil
  attr :rerun_recorded, :boolean, required: true
  attr :jidoka_prefix, :string, required: true

  def draft_card(assigns) do
    ~H"""
    <section
      id={"agent-draft-#{@draft.id}"}
      class="chat-work-card space-y-3"
      data-approved={to_string(@draft.approved)}
    >
      <div class="chat-work-card-heading">
        <h3>{@draft.document["name"]}</h3>
        <span :if={!@draft.approved} class="chat-work-card-state">Awaiting approval</span>
      </div>
      <p :if={@draft.proposal} class="break-words text-sm">
        Agent ID {@draft.document["id"]}
      </p>
      <p :if={revision = @revision} class="text-sm">
        <span id={"operator-saved-revision-#{@draft.id}"}>Saved revision {revision.definition_version}</span>
        <span class="mx-1">·</span>
        <span id={"operator-live-revision-#{@draft.id}"}>
          {if(revision.live_revision,
            do: "Live revision #{revision.live_revision}",
            else: "Agent is inactive"
          )}
        </span>
      </p>
      <%= if @draft.approved do %>
        <p>Approved as revision {@draft.approved_revision}.</p>
        <div class="flex flex-wrap items-center gap-3">
          <.button
            :if={@draft.proposal && @draft.proposal["run_id"]}
            id={"operator-rerun-#{@draft.id}"}
            phx-click={
              if(@rerun_recorded, do: "open-operator-test-result", else: "rerun-operator-test")
            }
            phx-value-draft={@draft.id}
            phx-value-id={@draft.proposal["rerun_id"]}
            class="btn btn-primary chat-work-primary"
            phx-disable-with={if(@rerun_recorded, do: "Opening result…", else: "Starting test…")}
          >
            {if(@rerun_recorded,
              do: "View rerun result",
              else: "Run same input on revision #{@draft.approved_revision}"
            )}
          </.button>
          <.button
            :if={!(@draft.proposal && @draft.proposal["run_id"])}
            id={"operator-open-test-#{@draft.id}"}
            phx-click="open-operator-test"
            phx-value-agent={@draft.document["id"]}
          >
            Run a test
          </.button>
          <.button
            id={"approved-agent-chat-#{@draft.id}"}
            phx-click="open-agent-chat"
            phx-value-agent={@draft.document["id"]}
          >
            Open chat
          </.button>
          <.link
            id={"approved-agent-test-#{@draft.id}"}
            navigate={JidokaWeb.path(assigns, ~p"/agents/#{@draft.document["id"]}?view=tests")}
            class="underline"
          >
            Open in workbench
          </.link>
        </div>
      <% else %>
        <.revision_diff :if={@draft.proposal} proposal={@draft.proposal} />
        <button
          :if={
            @draft.proposal && @revision &&
              @revision.stream_version !=
                @draft.proposal["base"]
          }
          id={"review-latest-agent-revision-#{@draft.id}"}
          type="button"
          phx-click="review-latest-agent-revision"
          phx-value-draft={@draft.id}
          phx-value-version={@draft.version}
          class="text-sm underline"
        >Review against latest revision</button>
        <dl :if={!@draft.proposal} class="grid gap-2 text-sm sm:grid-cols-2">
          <div>
            <dt class="font-medium">Agent ID</dt><dd>{@draft.document["id"]}</dd>
          </div>
          <div>
            <dt class="font-medium">Model</dt><dd class="break-all">{@draft.model}</dd>
          </div>
          <div class="sm:col-span-2">
            <dt class="font-medium">Instructions</dt><dd>
              <span class="whitespace-pre-wrap break-words">{@draft.prompt}</span>
            </dd>
          </div>
          <div>
            <dt class="font-medium">Tools</dt><dd>None</dd>
          </div>
          <div :if={@draft.document["schedules"] not in [nil, []]} class="sm:col-span-2">
            <dt class="font-medium">Schedules</dt>
            <dd class="whitespace-pre-wrap break-words">
              {field_value(@draft.document["schedules"])}
            </dd>
          </div>
        </dl>
        <details :if={!@draft.proposal} class="text-sm">
          <summary class="cursor-pointer font-medium">Edit draft</summary>
          <.form
            :let={form}
            for={draft_form(@draft)}
            id={"edit-agent-draft-#{@draft.id}"}
            phx-submit="edit-agent-draft"
            class="mt-3"
          >
            <input
              type="hidden"
              name={form[:draft_id].name}
              value={form[:draft_id].value}
            />
            <input type="hidden" name={form[:version].name} value={form[:version].value} />
            <.input field={form[:id]} label="Agent ID" required />
            <.input field={form[:name]} label="Name" required />
            <.input field={form[:prompt]} label="Instructions" type="textarea" required />
            <.input field={form[:model]} label="Model" required />
            <.button>Save draft edits</.button>
          </.form>
        </details>
        <button
          type="button"
          class="btn btn-primary chat-work-primary"
          id={"approve-agent-draft-#{@draft.id}"}
          phx-click="approve-agent-draft"
          phx-value-draft={@draft.id}
          phx-value-version={@draft.version}
        >
          {if(@draft.proposal, do: "Approve revision", else: "Approve Agent")}
        </button>
      <% end %>
    </section>
    """
  end

  attr :proposal, :map, required: true

  def revision_diff(assigns) do
    ~H"""
    <div class="space-y-3">
      <p class="text-sm">Based on revision {@proposal["base"]}.</p>
      <a
        :if={@proposal["run_id"]}
        href={"#operator-test-#{@proposal["run_id"]}"}
        phx-click="open-operator-test-result"
        phx-value-id={@proposal["run_id"]}
        class="text-sm underline"
      >Open the failed test</a>
      <div :for={{field, change} <- Enum.sort(@proposal["changes"])} class="space-y-1">
        <h3 class="text-sm font-semibold">{field_label(field)}</h3>
        <dl class="grid gap-2 text-sm sm:grid-cols-2">
          <div class="rounded border border-base-300 p-2">
            <dt class="font-medium">Before</dt>
            <dd class="whitespace-pre-wrap break-words">{field_value(change["before"])}</dd>
          </div>
          <div class="rounded border border-base-300 p-2">
            <dt class="font-medium">Proposed</dt>
            <dd class="whitespace-pre-wrap break-words">{field_value(change["after"])}</dd>
          </div>
        </dl>
      </div>
    </div>
    """
  end

  attr :test, :map, required: true

  def test_form(assigns) do
    ~H"""
    <.form
      for={@test.form}
      id="operator-test-form"
      phx-submit="start-operator-test"
      class="chat-work-card space-y-3"
    >
      <h3 class="font-semibold">Test {@test.name}</h3>
      <p class="chat-work-detail">Saved revision {@test.revision} · Isolated Session</p>
      <.input
        id="operator-test-input"
        field={@test.form[:input]}
        type="textarea"
        label="Test input"
        rows="3"
        phx-mounted={JS.focus()}
        required
      />
      <.input
        field={@test.form[:expectation]}
        label="Expected text (optional)"
        maxlength="1000"
        aria-describedby="operator-test-expectation-hint"
      />
      <p id="operator-test-expectation-hint" class="text-sm text-base-content/70">
        If you enter text, the reply must contain that exact text.
      </p>
      <div class="flex flex-wrap gap-3">
        <.button variant="primary" class="chat-work-primary" phx-disable-with="Starting test…">
          Run isolated test
        </.button>
        <button type="button" phx-click="cancel-operator-test" class="text-sm underline">
          Cancel
        </button>
      </div>
    </.form>
    """
  end

  attr :run, :map, required: true
  attr :id, :string, required: true

  def test_result(assigns) do
    ~H"""
    <article
      id={@id}
      data-status={@run.status}
      tabindex="-1"
      aria-live="polite"
      class="chat-work-card chat-work-result space-y-3"
    >
      <header class="space-y-1">
        <h3 class="chat-work-result-heading font-semibold">
          <.icon name={status_icon(@run.status)} class="size-4 shrink-0" />
          {status(@run.status)}
        </h3>
        <p class="break-words text-sm">{@run.agent_id} · Revision {@run.revision} · {@run.model}</p>
      </header>
      <dl class="space-y-2 text-sm">
        <div :if={Map.get(@run, :stage)}>
          <dt class="font-medium">{stage(@run.stage)}</dt>
          <dd>{@run.reason} {next_action(@run.stage)}</dd>
        </div>
        <div>
          <dt class="font-medium">Input</dt>
          <dd data-test-field="input" class="whitespace-pre-wrap break-words">{@run.input}</dd>
        </div>
        <div :if={Map.get(@run, :expectation)}>
          <dt class="font-medium">Expected text</dt>
          <dd class="whitespace-pre-wrap break-words">{@run.expectation}</dd>
        </div>
        <div :if={Map.get(@run, :output)}>
          <dt class="font-medium">Reply</dt>
          <dd data-test-field="output" class="whitespace-pre-wrap break-words">{@run.output}</dd>
        </div>
      </dl>
      <a
        :if={@run.rerun_of}
        href={"#operator-test-#{@run.rerun_of}"}
        phx-click="open-operator-test-result"
        phx-value-id={@run.rerun_of}
        class="text-sm underline"
      >
        Open original test
      </a>
      <.button
        :if={@run.status == :failed}
        id={"ask-operator-fix-#{@run.id}"}
        phx-click="ask-operator-for-test-fix"
        phx-value-run={@run.id}
        class="btn btn-primary chat-work-primary"
        phx-disable-with="Sending request…"
      >
        Ask Operator for a fix
      </.button>
    </article>
    """
  end

  defp draft_form(draft) do
    to_form(
      %{
        "draft_id" => draft.id,
        "version" => Integer.to_string(draft.version),
        "id" => draft.document["id"],
        "name" => draft.document["name"],
        "prompt" => draft.prompt,
        "model" => draft.model
      },
      as: :draft,
      id: "draft-fields-#{draft.id}"
    )
  end

  defp field_label("prompt"), do: "Instructions"
  defp field_label(field), do: String.capitalize(field)

  defp field_value(schedules) when is_list(schedules), do: Jason.encode!(schedules, pretty: true)
  defp field_value(value), do: value

  defp status(:running), do: "Test in progress"
  defp status(:succeeded), do: "Test passed"
  defp status(:failed), do: "Test failed"
  defp status(:unknown), do: "Test outcome unknown"

  defp status_icon(:running), do: "hero-clock"
  defp status_icon(:succeeded), do: "hero-check-circle"
  defp status_icon(:failed), do: "hero-exclamation-circle"
  defp status_icon(:unknown), do: "hero-question-mark-circle"

  defp stage(:inference), do: "Model request"
  defp stage(:expectation), do: "Reply check"
  defp stage(:response), do: "Agent reply"
  defp stage(:runtime), do: "Agent runtime"
  defp stage(:setup), do: "Test setup"
  defp stage(other), do: other |> Atom.to_string() |> String.capitalize()

  defp next_action(:inference), do: "Check the model before you run the test again."
  defp next_action(:expectation), do: "Review the reply and change the instructions if necessary."
  defp next_action(:response), do: "Check that the instructions ask for a text reply."
  defp next_action(_stage), do: nil
end
