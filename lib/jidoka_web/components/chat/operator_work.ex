defmodule JidokaWeb.Chat.OperatorWork do
  @moduledoc false
  use JidokaWeb, :html

  attr :proposal, :map, required: true

  def revision_diff(assigns) do
    ~H"""
    <div class="space-y-3">
      <p class="text-sm">Based on revision {@proposal["base"]}.</p>
      <a
        :if={@proposal["run_id"]}
        href={"#operator-test-#{@proposal["run_id"]}"}
        class="text-sm underline"
      >Open the failed test</a>
      <div :for={{field, change} <- Enum.sort(@proposal["changes"])} class="space-y-1">
        <h3 class="text-sm font-semibold">{field_label(field)}</h3>
        <dl class="grid gap-2 text-sm sm:grid-cols-2">
          <div class="rounded border border-base-300 p-2">
            <dt class="font-medium">Before</dt>
            <dd class="whitespace-pre-wrap break-words">{change["before"]}</dd>
          </div>
          <div class="rounded border border-base-300 p-2">
            <dt class="font-medium">Proposed</dt>
            <dd class="whitespace-pre-wrap break-words">{change["after"]}</dd>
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
      class="space-y-3 rounded-lg border border-base-300 bg-base-100 p-4"
    >
      <h2 class="font-semibold">Test {@test.agent} on revision {@test.revision}</h2>
      <.input field={@test.form[:input]} type="textarea" label="Test input" rows="3" required />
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
        <.button phx-disable-with="Starting test…">Run isolated test</.button>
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
      aria-live="polite"
      class="space-y-3 rounded-lg border border-base-300 bg-base-100 p-4"
    >
      <header class="space-y-1">
        <h3 class="font-semibold">{status(@run.status)}</h3>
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
      <a :if={@run.rerun_of} href={"#operator-test-#{@run.rerun_of}"} class="text-sm underline">
        Open original test
      </a>
      <.button
        :if={@run.status == :failed}
        id={"ask-operator-fix-#{@run.id}"}
        phx-click="ask-operator-for-test-fix"
        phx-value-run={@run.id}
        phx-disable-with="Sending request…"
      >
        Ask Operator for a fix
      </.button>
    </article>
    """
  end

  defp field_label("prompt"), do: "Instructions"
  defp field_label(field), do: String.capitalize(field)

  defp status(:running), do: "Test in progress"
  defp status(:succeeded), do: "Test passed"
  defp status(:failed), do: "Test failed"
  defp status(:unknown), do: "Test outcome unknown"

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
