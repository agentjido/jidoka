defmodule JidokaWeb.Chat.OperatorWork do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI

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
    <UI.Feedback.empty_state
      id="operator-welcome"
      title="What should your Agent do?"
      description="Describe a task or use an example. The Operator prepares a draft for your review."
      class="chat-operator-welcome"
    >
      <:actions>
        <div class="chat-operator-starters">
          <UI.Button.button
            :for={starter <- @starters}
            id={"operator-starter-#{starter.id}"}
            variant="secondary"
            phx-click="operator-starter"
            phx-value-starter={starter.id}
          >
            <:start_icon><.icon name={starter.icon} class="size-5" /></:start_icon>
            <span><strong>{starter.title}</strong><small>{starter.detail}</small></span>
          </UI.Button.button>
        </div>
      </:actions>
    </UI.Feedback.empty_state>
    """
  end

  attr :mode, :atom, required: true
  attr :pending, :integer, required: true
  attr :has_work, :boolean, required: true

  def panel_control(assigns) do
    ~H"""
    <UI.Button.button
      :for={
        {screen, open} <- [
          {"wide", @mode == :open || (@mode == :auto && @has_work)},
          {"narrow", @mode == :open}
        ]
      }
      id={"operator-work-toggle-#{screen}"}
      variant="secondary"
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
      <UI.Badge.badge
        :if={@pending > 0 && !(open && screen == "narrow")}
        tone="info"
        data-work-count
      >
        {@pending}<span class="jidoka-visually-hidden"> awaiting approval</span>
      </UI.Badge.badge>
    </UI.Button.button>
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
      class="jidoka-stack chat-work-test-picker"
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
    <UI.Layout.panel
      id={"agent-draft-#{@draft.id}"}
      surface="well"
      title={@draft.document["name"]}
      title_level="h3"
      class="jidoka-stack chat-work-card"
      data-approved={to_string(@draft.approved)}
    >
      <UI.Badge.badge :if={!@draft.approved} tone="warning">Awaiting approval</UI.Badge.badge>
      <p :if={@draft.proposal} class="break-words">
        Agent ID {@draft.document["id"]}
      </p>
      <p :if={revision = @revision}>
        <span id={"operator-saved-revision-#{@draft.id}"}>Saved revision {revision.definition_version}</span>
        <span aria-hidden="true"> · </span>
        <span id={"operator-live-revision-#{@draft.id}"}>
          {if(revision.live_revision,
            do: "Live revision #{revision.live_revision}",
            else: "Agent is inactive"
          )}
        </span>
      </p>
      <%= if @draft.approved do %>
        <p>Approved as revision {@draft.approved_revision}.</p>
        <div class="jidoka-chat-actions">
          <.button
            :if={@draft.proposal && @draft.proposal["run_id"]}
            id={"operator-rerun-#{@draft.id}"}
            phx-click={
              if(@rerun_recorded, do: "open-operator-test-result", else: "rerun-operator-test")
            }
            phx-value-draft={@draft.id}
            phx-value-id={@draft.proposal["rerun_id"]}
            variant="primary"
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
          <UI.Navigation.link
            id={"approved-agent-test-#{@draft.id}"}
            navigate={JidokaWeb.path(assigns, ~p"/agents/#{@draft.document["id"]}?view=tests")}
          >
            Open in workbench
          </UI.Navigation.link>
        </div>
      <% else %>
        <.revision_diff :if={@draft.proposal} proposal={@draft.proposal} />
        <UI.Button.button
          :if={
            @draft.proposal && @revision &&
              @revision.stream_version !=
                @draft.proposal["base"]
          }
          id={"review-latest-agent-revision-#{@draft.id}"}
          variant="quiet"
          phx-click="review-latest-agent-revision"
          phx-value-draft={@draft.id}
          phx-value-version={@draft.version}
        >
          Review against latest revision
        </UI.Button.button>
        <UI.Data.facts :if={!@draft.proposal}>
          <:item label="Agent ID">{@draft.document["id"]}</:item>
          <:item label="Model"><span class="break-all">{@draft.model}</span></:item>
          <:item label="Instructions">
            <span class="chat-work-text">{@draft.prompt}</span>
          </:item>
          <:item label="Tools">None</:item>
          <:item :if={@draft.document["schedules"] not in [nil, []]} label="Schedules">
            <span class="chat-work-text">{field_value(@draft.document["schedules"])}</span>
          </:item>
        </UI.Data.facts>
        <UI.Navigation.disclosure :if={!@draft.proposal}>
          <:summary>Edit draft</:summary>
          <.form
            :let={form}
            for={draft_form(@draft)}
            id={"edit-agent-draft-#{@draft.id}"}
            phx-submit="edit-agent-draft"
            class="jidoka-stack"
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
        </UI.Navigation.disclosure>
        <UI.Button.button
          id={"approve-agent-draft-#{@draft.id}"}
          variant="primary"
          phx-click="approve-agent-draft"
          phx-value-draft={@draft.id}
          phx-value-version={@draft.version}
        >
          {if(@draft.proposal, do: "Approve revision", else: "Approve Agent")}
        </UI.Button.button>
      <% end %>
    </UI.Layout.panel>
    """
  end

  attr :proposal, :map, required: true

  def revision_diff(assigns) do
    ~H"""
    <div class="jidoka-stack">
      <p>Based on revision {@proposal["base"]}.</p>
      <UI.Navigation.link
        :if={@proposal["run_id"]}
        href={"#operator-test-#{@proposal["run_id"]}"}
        phx-click="open-operator-test-result"
        phx-value-id={@proposal["run_id"]}
      >
        Open the failed test
      </UI.Navigation.link>
      <section
        :for={{field, change} <- Enum.sort(@proposal["changes"])}
        class="jidoka-stack"
        aria-label={field_label(field)}
      >
        <h4>{field_label(field)}</h4>
        <UI.Data.facts class="chat-work-change">
          <:item label="Before">
            <span class="chat-work-text">{field_value(change["before"])}</span>
          </:item>
          <:item label="Proposed">
            <span class="chat-work-text">{field_value(change["after"])}</span>
          </:item>
        </UI.Data.facts>
      </section>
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
      class="jidoka-panel jidoka-stack chat-work-card"
      data-surface="well"
    >
      <h3>Test {@test.name}</h3>
      <p>Saved revision {@test.revision} · Isolated Session</p>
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
      <p id="operator-test-expectation-hint" class="jidoka-field__help">
        If you enter text, the reply must contain that exact text.
      </p>
      <div class="jidoka-chat-actions">
        <.button variant="primary" phx-disable-with="Starting test…">
          Run isolated test
        </.button>
        <UI.Button.button variant="quiet" phx-click="cancel-operator-test">Cancel</UI.Button.button>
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
      class="jidoka-panel jidoka-stack chat-work-card chat-work-result"
      data-surface="well"
    >
      <header>
        <h3>
          <UI.Feedback.status_indicator
            state={status_state(@run.status)}
            label={status(@run.status)}
          />
        </h3>
        <p class="break-words">{@run.agent_id} · Revision {@run.revision} · {@run.model}</p>
      </header>
      <UI.Data.facts>
        <:item :if={Map.get(@run, :stage)} label={stage(@run.stage)}>
          {@run.reason} {next_action(@run.stage)}
        </:item>
        <:item label="Input">
          <span data-test-field="input" class="chat-work-text">{@run.input}</span>
        </:item>
        <:item :if={Map.get(@run, :expectation)} label="Expected text">
          <span class="chat-work-text">{@run.expectation}</span>
        </:item>
        <:item :if={Map.get(@run, :output)} label="Reply">
          <span data-test-field="output" class="chat-work-text">{@run.output}</span>
        </:item>
      </UI.Data.facts>
      <UI.Navigation.link
        :if={@run.rerun_of}
        href={"#operator-test-#{@run.rerun_of}"}
        phx-click="open-operator-test-result"
        phx-value-id={@run.rerun_of}
      >
        Open original test
      </UI.Navigation.link>
      <.button
        :if={@run.status == :failed}
        id={"ask-operator-fix-#{@run.id}"}
        phx-click="ask-operator-for-test-fix"
        phx-value-run={@run.id}
        variant="primary"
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

  defp status_state(:running), do: "running"
  defp status_state(:succeeded), do: "complete"
  defp status_state(:failed), do: "failed"
  defp status_state(:unknown), do: "unknown"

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
