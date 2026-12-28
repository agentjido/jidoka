# Jidoka

[![Hex.pm](https://img.shields.io/hexpm/v/jidoka.svg)](https://hex.pm/packages/jidoka)
[![Hex Docs](https://img.shields.io/badge/hex-docs-lightgreen.svg)](https://hexdocs.pm/jidoka/0.9.0/)
[![License](https://img.shields.io/hexpm/l/jidoka.svg)](https://github.com/agentjido/jidoka/blob/main/LICENSE)
[![Ecosystem](https://img.shields.io/badge/ecosystem-jido.run-0ea5e9.svg)](https://jido.run/ecosystem)
[![Discord](https://img.shields.io/badge/discord-join-5865F2.svg?logo=discord&logoColor=white)](https://jido.run/discord)

Jidoka is an Elixir agent framework for developers who add LLM agents with
tools to their applications. You declare an agent in a Spark DSL or import it
from YAML, and Jidoka runs each model and tool turn for you: it validates tool
arguments, pauses risky calls for approval, checks structured results, and
records every model and tool call so you can inspect, test, and resume turns.

Jidoka requires Jido 2.x and installs it, with ReqLLM, as a dependency; you write Jidoka agents, not Jido agents.
[Documentation](https://hexdocs.pm/jidoka/0.9.0/) · [Jido ecosystem](https://jido.run/ecosystem)

> **Status:** This README documents 0.9.0, the latest Hex release, for
> evaluation. It is beta, and its archived [source](https://github.com/agentjido/jidoka-legacy/tree/v0.9.0)
> gets no fixes. Unreleased [Jidoka 1.0](https://github.com/agentjido/jidoka/blob/main/docs/jidoka-1.0-preview.md)
> on `main` replaces it with a Phoenix application and a different API.

## Why Jidoka?

Calling a model is easy until the model calls your code. Then each agent needs
a tool loop, argument checks, turn limits, a stop before a refund, retries that
don't repeat side effects, and tests that don't spend tokens. Jidoka provides
that loop once, records every model and tool call, and routes both through one
boundary that tests can replace.

- **Checked tool arguments:** the tool schema is the model's contract, enforced
  before your code runs ([Quick start](#quick-start)).
- **Approval before side effects:** a turn pauses as a snapshot and resumes
  once approved ([example](#require-approval-before-a-tool-runs)).
- **Validated results:** a schema checks the answer and asks the model to
  repair it ([example](#return-validated-structured-data)).
- **Offline tests:** a function replaces the model in ExUnit
  ([example](#test-an-agent-with-an-eval-case)).
- **Agents as data:** YAML resolves code only through your registries
  ([example](#load-an-agent-from-yaml)).
- **Composable work:** a multi-step workflow is one tool to the model
  ([example](#expose-a-workflow-as-one-tool)).

## Requirements

- Elixir 1.18 or later. No database.
- For [live calls](#call-a-real-model) only, a ReqLLM provider key such as `OPENAI_API_KEY`.

## Installation

Add Jidoka to `deps/0` in `mix.exs`, together with two pins:

```elixir
def deps do
  [
    {:jidoka, "~> 0.9.0"},
    {:runic, "0.1.0-alpha.8"},
    {:zoi, "~> 0.18.0"}
  ]
end
```

Run `mix deps.get`. The pins are needed because Jidoka 0.9.0 accepts newer
Runic and Zoi releases than it was tested with, and they break it. Without the
pins, a new project resolves Runic 0.1.0-alpha.14, and every turn fails with
`Runic.Identity.CanonicalError`. Zoi 0.20 stops the model catalog from loading,
so live calls fail. Jidoka starts its own OTP application; no other setup is
needed.

## Quick start

This script defines a tool and an agent and runs one turn. A small function
stands in for the model, so it runs with no API key or network. Jidoka still
does the real work: it validates the tool call, runs your Action, and records
both calls. Save it as `quickstart.exs` in your project and run
`mix run quickstart.exs`.

```elixir
defmodule MyApp.LocalTime do
  use Jidoka.Action,
    name: "local_time",
    description: "Returns the local time for a city.",
    schema: Zoi.object(%{city: Zoi.string()})

  @impl true
  def run(%{city: city}, _context), do: {:ok, %{city: city, time: "09:30"}}
end

defmodule MyApp.TimeAgent do
  use Jidoka.Agent

  agent :time_agent do
    model "openai:gpt-4o-mini"
    instructions "Use local_time when the user asks for the time."
  end

  tools do
    action MyApp.LocalTime
  end
end

# The tools the model would see. Preflight never calls a provider.
{:ok, preflight} = Jidoka.preflight(MyApp.TimeAgent, "What time is it in Chicago?")
IO.inspect(Enum.map(preflight.prompt.operations, & &1.name))
#=> ["local_time"]

# Stands in for the model: request the tool first, then answer.
llm = fn _intent, journal, _context ->
  case map_size(journal.results) do
    0 -> {:ok, %{type: :operation, name: "local_time", arguments: %{"city" => "Chicago"}}}
    _ -> {:ok, %{type: :final, content: "It is 09:30 in Chicago."}}
  end
end

{:ok, result} = Jidoka.turn(MyApp.TimeAgent, "What time is it in Chicago?", llm: llm)

IO.inspect(result.content)
#=> "It is 09:30 in Chicago."

IO.inspect(for %{kind: :operation, output: output} <- Map.values(result.journal.results), do: output)
#=> [%{"city" => "Chicago", "time" => "09:30"}]
```

The journal shows that your Action ran with the arguments the model sent.
Without the `llm:` option, the same call goes to `openai:gpt-4o-mini` through
ReqLLM; [Call a real model](#call-a-real-model) shows that path.

## How it works

Jidoka keeps an agent's definition as data and runs each turn as a loop of
recorded calls:

```text
Agent DSL module, or YAML/JSON import
  -> Jidoka.Agent.Spec    model, instructions, tools, controls, result schema
  -> Jidoka.Turn.Plan     turn limit (default 8 model calls) and timeout (30 s)
  -> each loop step:
       assemble the prompt: instructions, recalled memory, tool contracts
       -> :llm effect        ReqLLM, or the function you pass as llm:
       -> :operation effects your Actions, workflows, MCP or browser tools
  -> {:ok, %Jidoka.Turn.Result{}} or {:hibernate, snapshot}
```

The pieces:

- **Spec**: an immutable `Jidoka.Agent.Spec` compiled from the DSL or an
  import. It holds no processes, provider clients, or credentials.
- **Operation**: the contract for one tool, with a name, description, JSON
  schema, and idempotency rule. `Jidoka.Action` wraps `Jido.Action`; workflows,
  MCP tools, browser tools, and subagents normalize to the same contract.
- **Effect and journal**: every model or tool call is an effect, recorded as an
  intent and a result. The journal makes inspection, replay, resume, and
  idempotency checks possible.
- **Control and snapshot**: controls check input, tool calls, and output. A
  tool-call control can pause the turn and return a serializable snapshot.
- **Session and memory**: a session stores requests, snapshots, and pending
  reviews across turns. Memory recalls earlier facts into the next prompt.
- **Capabilities**: the `llm:` and `operations:` options replace the model or
  tool execution for one call, which is how tests stay offline.

The model replies in a provider-neutral decision format: a final answer or a
request for one named operation. Jidoka 0.9.0 doesn't use providers' native
tool-calling APIs.

Your application owns the agent modules, tool code, provider credentials,
approval decisions, and durable stores. Jidoka owns prompt assembly, the tool
loop, argument and result validation, the journal, pause and resume, and
supervision when you host agents as processes.

Most code needs only the [`Jidoka`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html) module:

| Need | Call | Success shape |
| --- | --- | --- |
| Final text | [`Jidoka.chat/3`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#chat/3) | `{:ok, text}` |
| Full result, usage, events, and journal | [`Jidoka.turn/3`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#turn/3) | `{:ok, %Jidoka.Turn.Result{}}` |
| Conversation state across turns | [`Jidoka.session/2`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#session/2), then `chat/3` | `{:ok, session, text}` |
| Resume after approval | [`Jidoka.approve/3`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#approve/3) or [`Jidoka.resume/2`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#resume/2) | `{:ok, %Jidoka.Turn.Result{}}` |
| The prompt, without calling a model | [`Jidoka.preflight/3`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#preflight/3) | `{:ok, preflight}` |
| The compiled spec and plan | [`Jidoka.inspect/2`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#inspect/2) | a map |
| A supervised agent process | [`Jidoka.start_agent/2`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#start_agent/2) | `{:ok, pid}` |

A turn paused by a control returns `{:hibernate, snapshot}` instead, or
`{:hibernate, session, snapshot}` for a session.
[Core Concepts](https://hexdocs.pm/jidoka/0.9.0/core-concepts.html) and
[Public Facade](https://hexdocs.pm/jidoka/0.9.0/public-facade.html) cover the
rest of the API.

## Examples

Each example is a complete script for your project's root; run it with
`mix run <file>`. All except the first replace the model with a function, so
they need no API key and make no network calls.

### Call a real model

This script needs `OPENAI_API_KEY` in the environment. It sends one request to
OpenAI, which is billed to that key. Save it as `live.exs`.

```elixir
defmodule MyApp.Assistant do
  use Jidoka.Agent

  agent :assistant do
    model "openai:gpt-4o-mini"
    instructions "Answer clearly and briefly."
  end
end

{:ok, result} = Jidoka.turn(MyApp.Assistant, "In one sentence, what does an OTP supervisor do?")

IO.puts(result.content)
IO.inspect(Map.take(result.usage, [:input_tokens, :output_tokens, :total_tokens]))
```

It prints one sentence from the model, then the token counts for the turn.
Model output varies. Without a key, `turn/3` returns
`{:error, %Jidoka.Error.ExecutionError{}}`, and the match raises; the error's
cause names `OPENAI_API_KEY`. To use Anthropic, set `model` to an `anthropic:` model
and export `ANTHROPIC_API_KEY`.
[Live LLM Tool Loop](https://hexdocs.pm/jidoka/0.9.0/live-llm-tool-loop.html)
checks a real tool call end to end.

### Require approval before a tool runs

`approval:` on a tool pauses the turn before the tool runs. The turn returns a
snapshot that you can store, show to a reviewer, and resume later. The Action
prints a line when it runs, so you can see it doesn't run until approval. Save
this as `approval.exs`.

```elixir
defmodule Billing.RefundOrder do
  use Jidoka.Action,
    name: "refund_order",
    description: "Refunds one order.",
    schema: Zoi.object(%{order_id: Zoi.string()})

  @impl true
  def run(%{order_id: order_id}, _context) do
    IO.puts("Refund issued for #{order_id}")
    {:ok, %{order_id: order_id, refunded: true}}
  end
end

defmodule Billing.SupportAgent do
  use Jidoka.Agent

  agent :billing_support do
    model "openai:gpt-4o-mini"
    instructions "Use refund_order when the customer asks for a refund."
  end

  tools do
    action Billing.RefundOrder,
      idempotency: :unsafe_once,
      approval: [reason: :refund_requires_review, message: "Review the refund first."]
  end
end

# Stands in for the model: request the refund, then answer.
llm = fn _intent, journal, _context ->
  case map_size(journal.results) do
    0 -> {:ok, %{type: :operation, name: "refund_order", arguments: %{"order_id" => "A1001"}}}
    _ -> {:ok, %{type: :final, content: "Refunded order A1001."}}
  end
end

{:hibernate, snapshot} = Jidoka.turn(Billing.SupportAgent, "Refund order A1001", llm: llm)
{:ok, [review]} = Jidoka.pending_reviews(snapshot)
IO.inspect({review.operation, review.arguments, review.reason})
#=> {"refund_order", %{"order_id" => "A1001"}, :refund_requires_review}

# Later, after a person approves:
{:ok, result} = Jidoka.approve(snapshot, review, llm: llm)
IO.inspect(result.content)
#=> "Refunded order A1001."
```

"Refund issued for A1001" prints only after `approve/3`. [`Jidoka.deny/3`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#deny/3)
returns an error and never runs the tool. `idempotency: :unsafe_once` forbids
automatic retries, and Jidoka refuses to plan a turn for such a tool without
approval or another control.
[Human In The Loop](https://hexdocs.pm/jidoka/0.9.0/human-in-the-loop.html)
covers expiry, conditional approval, and storing snapshots.

### Remember earlier turns

A single turn starts from the agent's instructions alone. To carry facts
forward, declare `memory` on the agent and pass a memory store and a
conversation ID on each call. With `capture: :conversation`, Jidoka saves each
exchange and recalls matching entries into the next prompt. This script uses
the in-memory store, which loses its data when the VM stops. Save it as
`memory.exs`.

```elixir
defmodule Support.Assistant do
  use Jidoka.Agent

  agent :support_assistant do
    model "openai:gpt-4o-mini"
    instructions "Answer clearly and briefly."
    memory scope: :session, capture: :conversation, max_entries: 5
  end
end

# Stands in for the model: reports what Jidoka recalled into the prompt.
llm = fn intent, _journal, _context ->
  case intent.payload.prompt.memory.entries do
    [] -> {:ok, %{type: :final, content: "Noted."}}
    entries -> {:ok, %{type: :final, content: Enum.map_join(entries, "\n", & &1.content)}}
  end
end

{:ok, pid} = Jidoka.Memory.Store.InMemory.start_link([])
opts = [llm: llm, memory_store: {Jidoka.Memory.Store.InMemory, pid: pid}, session_id: "ticket-42"]

{:ok, _} = Jidoka.chat(Support.Assistant, "My team is called Platform.", opts)
{:ok, recalled} = Jidoka.chat(Support.Assistant, "What is my team called?", opts)

IO.puts(recalled)
```

It prints the first exchange, which Jidoka added to the second prompt as a
"Relevant memory" system message:

```text
User: My team is called Platform.
Assistant: Noted.
```

A session ([`Jidoka.session/2`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#session/2)) stores requests, snapshots, and pending reviews
between turns, but it doesn't add earlier messages to the prompt by itself; use
memory for that. [Memory](https://hexdocs.pm/jidoka/0.9.0/memory.html) and
[Sessions And Stores](https://hexdocs.pm/jidoka/0.9.0/sessions-and-stores.html)
cover custom and durable stores.

### Return validated structured data

A `result` schema makes the turn return checked data in `result.value` as well
as text. When the model's answer fails the schema, Jidoka asks it to repair the
answer, up to `max_repairs` times. Save this as `triage.exs`.

```elixir
defmodule Triage.Agent do
  use Jidoka.Agent

  agent :ticket_triage do
    model "openai:gpt-4o-mini"
    instructions "Classify the support ticket."

    result schema:
             Zoi.object(%{
               category: Zoi.enum(["billing", "bug", "question"]),
               priority: Zoi.integer() |> Zoi.gte(1) |> Zoi.lte(3)
             }),
           max_repairs: 1
  end
end

# Stands in for the model: the first answer breaks the schema, the repair fixes it.
llm = fn _intent, journal, _context ->
  priority = if map_size(journal.results) == 0, do: 7, else: 2
  {:ok, %{type: :final, content: "Billing.", result: %{"category" => "billing", "priority" => priority}}}
end

{:ok, result} = Jidoka.turn(Triage.Agent, "I was charged twice this month.", llm: llm)

IO.inspect({result.value, map_size(result.journal.results)})
#=> {%{priority: 2, category: "billing"}, 2}
```

The value has atom keys from the schema, and the journal shows two model calls:
the rejected answer and the repair. When repairs run out, `turn/3` returns an
error with the validation reason.
[Structured Results](https://hexdocs.pm/jidoka/0.9.0/structured-results.html)
adds output controls.

### Expose a workflow as one tool

Use a workflow when your code, not the model, should decide the steps behind a
tool. Steps read the workflow input, the run context, or earlier steps' output,
and the model sees one operation. Save this as `workflow.exs`.

```elixir
defmodule Refunds.Review do
  use Jidoka.Workflow

  workflow do
    id :refund_review
    description "Checks whether a refund can be issued automatically."
    input Zoi.object(%{order_id: Zoi.string(), amount: Zoi.float()})
  end

  steps do
    function :check_limit, {__MODULE__, :check_limit, 2},
      input: %{amount: input(:amount), limit: context(:auto_refund_limit)}

    function :decide, {__MODULE__, :decide, 2},
      input: %{order_id: input(:order_id), check: from(:check_limit)}
  end

  output from(:decide)

  def check_limit(%{amount: amount, limit: limit}, _context), do: {:ok, %{within_limit: amount <= limit}}

  def decide(%{order_id: order_id, check: %{within_limit: ok?}}, _context) do
    {:ok, %{order_id: order_id, decision: if(ok?, do: "auto_approve", else: "needs_review")}}
  end
end

defmodule Refunds.Agent do
  use Jidoka.Agent

  agent :refund_agent do
    model "openai:gpt-4o-mini"
    instructions "Call review_refund before you answer a refund question."
  end

  tools do
    workflow Refunds.Review, as: :review_refund, forward_context: {:only, [:auto_refund_limit]}
  end
end

{:ok, output} =
  Jidoka.Workflow.run(Refunds.Review, %{"order_id" => "A1001", "amount" => 250.0},
    context: %{auto_refund_limit: 100.0}
  )

IO.inspect(output)
#=> %{decision: "needs_review", order_id: "A1001"}

{:ok, preflight} = Jidoka.preflight(Refunds.Agent, "Can I get a refund for A1001?")
IO.inspect(Enum.map(preflight.prompt.operations, & &1.name))
#=> ["review_refund"]
```

[`Jidoka.Workflow.run/3`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.Workflow.html#run/3) runs the workflow directly, which suits tests. In the
agent, `forward_context:` passes only the named context keys to the workflow.
[Workflows](https://hexdocs.pm/jidoka/0.9.0/workflows-2.html) covers actions as
steps, retries, and background runs.

### Load an agent from YAML

Agents stored outside your code, such as in an admin UI or a config repository,
import into the same spec as the DSL. Names in the document resolve only
through registries you pass, so a document can't reach modules you didn't list.
Save this as `import.exs`.

```elixir
defmodule Ops.LocalTime do
  use Jidoka.Action,
    name: "local_time",
    description: "Returns the local time for a city.",
    schema: Zoi.object(%{city: Zoi.string()})

  @impl true
  def run(%{city: city}, _context), do: {:ok, %{city: city, time: "09:30"}}
end

yaml = """
version: 1
agent:
  id: time_agent
  model: openai:gpt-4o-mini
  instructions: Call local_time when asked for the time.
tools:
  actions:
    - local_time
"""

registry = [actions: %{"local_time" => Ops.LocalTime}]

{:ok, spec} = Jidoka.import(yaml, registry)
{:ok, preflight} = Jidoka.preflight(spec, "What time is it in Lisbon?")
IO.inspect({spec.id, Enum.map(preflight.prompt.operations, & &1.name)})
#=> {"time_agent", ["local_time"]}

{:error, error} = Jidoka.import(String.replace(yaml, "local_time", "drop_tables"), registry)
IO.inspect(error.details.reason)
#=> {:unknown_registry_ref, :actions, "drop_tables"}
```

The imported `spec` works anywhere a DSL module does, including `chat/3` and
`turn/3`. [`Jidoka.export/2`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html#export/2) turns a spec back into JSON or YAML.
[Import (JSON/YAML)](https://hexdocs.pm/jidoka/0.9.0/import-json-yaml.html)
covers controls, schemas, and Ash resources in documents.

### Test an agent with an eval case

[`Jidoka.Eval.run_case/2`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.Eval.html#run_case/2) runs an agent, an input, and assertions through the
normal turn runtime. Combined with a scripted model, it gives you fast,
deterministic agent tests. Save this as `test/time_agent_eval_test.exs` and run
`mix test test/time_agent_eval_test.exs`.

```elixir
defmodule MyApp.TimeAgentEvalTest do
  use ExUnit.Case, async: true

  defmodule LocalTime do
    use Jidoka.Action,
      name: "local_time",
      description: "Returns the local time for a city.",
      schema: Zoi.object(%{city: Zoi.string()})

    @impl true
    def run(%{city: city}, _context), do: {:ok, %{city: city, time: "09:30"}}
  end

  defmodule TimeAgent do
    use Jidoka.Agent

    agent :time_agent do
      model "openai:gpt-4o-mini"
      instructions "Use local_time when the user asks for the time."
    end

    tools do
      action LocalTime
    end
  end

  # One scripted model decision per step: call the tool, then answer.
  defp llm(_intent, journal, _context) do
    case map_size(journal.results) do
      0 -> {:ok, %{type: :operation, name: "local_time", arguments: %{"city" => "Chicago"}}}
      _ -> {:ok, %{type: :final, content: "It is 09:30 in Chicago."}}
    end
  end

  test "answers with the tool result" do
    {:ok, run} =
      Jidoka.Eval.run_case(
        %{
          id: "chicago_time",
          agent: TimeAgent.spec(),
          input: "What time is it in Chicago?",
          assertions: %{contains: ["09:30"], operation_called: ["local_time"]}
        },
        llm: &llm/3
      )

    assert run.status == :passed
    assert run.observations.operation_calls == ["local_time"]
  end
end
```

The test passes. A failed assertion gives `status: :failed` with the expected
and actual values, and a paused turn gives `status: :error` with the snapshot.
[Testing And Evals](https://hexdocs.pm/jidoka/0.9.0/testing-and-evals.html)
covers the `operations:` capability and golden spec tests.

### Run an agent as a supervised process

For an agent shared across requests, start it under Jidoka's Jido runtime and
call it by ID. Save this as `process.exs`.

```elixir
defmodule Desk.Assistant do
  use Jidoka.Agent

  agent :desk_assistant do
    model "openai:gpt-4o-mini"
    instructions "Answer clearly and briefly."
  end
end

# Stands in for the model.
llm = fn _intent, _journal, _context -> {:ok, %{type: :final, content: "Hello from a process."}} end

{:ok, pid} = Desk.Assistant.start(id: "desk-1")
{:ok, text} = Jidoka.chat("desk-1", "Hello?", llm: llm)

IO.inspect({text, Jidoka.whereis("desk-1") == pid})
#=> {"Hello from a process.", true}

:ok = Jidoka.stop_agent("desk-1")
IO.inspect(Jidoka.whereis("desk-1"))
#=> nil
```

A string target sends the turn to the registered process instead of running it
in the caller. In an application, add [`Jidoka.Jido`](https://hexdocs.pm/jidoka/0.9.0/Jidoka.Jido.html) and
`{Desk.Assistant, jido: Jidoka.Jido}` to your supervision tree instead of
calling `start/1`.
[Jido Process Integration](https://hexdocs.pm/jidoka/0.9.0/jido-process-integration.html)
covers supervision, status, and completion.

## Configuration essentials

Provider keys stay in the process environment, where ReqLLM reads them at call
time; Jidoka never writes them into specs, snapshots, or journals. ReqLLM also
loads a `.env` file from the working directory when it starts, and values
already in the environment win. Application defaults apply to agents that don't
set their own:

```elixir
# config/runtime.exs
import Config

# Turn off .env loading where the deployment platform supplies credentials.
config :req_llm, load_dotenv: false

config :jidoka,
  default_model: "openai:gpt-4o-mini",
  default_max_model_turns: 8,
  default_turn_timeout_ms: 30_000
```

The built-in in-memory session and memory stores are for tests and single-node
development. Before live traffic:

- set an explicit model, generation settings, turn limit, and timeout;
- keep provider credentials in the host application or release environment;
- add approval or other controls to tools with side effects;
- choose idempotency rules that make retry and resume safe;
- keep sessions, snapshots, and memory in an application-owned durable store;
- redact sensitive prompt, tool, result, and trace data;
- record provider usage, errors, and final turn events;
- keep model and tool concurrency within provider and service limits;
- use scripted models in the normal test suite, and keep real-provider checks
  small and opt-in.

[Configuration](https://hexdocs.pm/jidoka/0.9.0/configuration.html),
[Idempotency And Safety](https://hexdocs.pm/jidoka/0.9.0/idempotency-and-safety.html),
and [Tracing And Events](https://hexdocs.pm/jidoka/0.9.0/tracing-and-events.html)
cover each item.

## When to use something else

- Use [ReqLLM](https://hex.pm/packages/req_llm) directly when you make single
  model requests and don't need tools, approval, or a turn journal. Jidoka uses
  ReqLLM for its model calls.
- Use [Jido](https://hex.pm/packages/jido) directly when you need your own
  stateful agents with Signal routing and state schemas. Jidoka 0.9.0 runs its
  agents on Jido 2.x, so you can still host them under Jido.
- Use Jidoka 1.0, unreleased on `main`, if you want a Phoenix application for
  authoring and chatting with Jido v3 agents rather than a library. It isn't on
  Hex yet.

## Documentation

Start here:

- [Getting Started](https://hexdocs.pm/jidoka/0.9.0/getting-started.html): build
  one agent, call a real model, and add a tool.
- [Core Concepts](https://hexdocs.pm/jidoka/0.9.0/core-concepts.html): specs,
  plans, turns, effects, and snapshots.
- [`Jidoka` module](https://hexdocs.pm/jidoka/0.9.0/Jidoka.html): the public
  facade.

Build and operate agents:

- [Agent DSL](https://hexdocs.pm/jidoka/0.9.0/agent-dsl.html) and
  [Tools And Operations](https://hexdocs.pm/jidoka/0.9.0/tools-and-operations.html):
  every agent option and tool source.
- [Controls](https://hexdocs.pm/jidoka/0.9.0/controls.html): input, tool-call,
  and output checks.
- [Inspection And Preflight](https://hexdocs.pm/jidoka/0.9.0/inspection-and-preflight.html):
  see what an agent will send and what a turn did.
- [Documentation Overview](https://hexdocs.pm/jidoka/0.9.0/documentation-overview.html):
  paths for production operators, integrations, and contract work.
- [Reference agents and Livebooks](https://github.com/agentjido/jidoka-legacy/tree/v0.9.0/examples):
  complete deterministic examples, such as a support agent with approval,
  from the 0.9.0 source.

## Versions and support

- **Release line:** 0.9.0 is the latest release of the 0.x line. Install it
  with `{:jidoka, "~> 0.9.0"}` and the pins in [Installation](#installation).
- **Versioning:** Jidoka is pre-1.0. A minor release, such as 0.10 or 1.0, can
  change the API, so the requirement stops before the next minor. Jidoka 1.0
  replaces the 0.x API and is in development on `main`; the
  [changelog](https://hexdocs.pm/jidoka/0.9.0/changelog.html) lists 0.x
  releases.
- **Elixir and OTP:** `mix.exs` requires Elixir `~> 1.18`. CI for 0.9.0 tested
  Elixir 1.18 on OTP 27 and 28, Elixir 1.19 on OTP 28, and Elixir 1.20 on
  OTP 29.
- **Fixes:** 0.9.x gets no fixes, including security fixes; its source
  repository is archived. Jidoka 1.0 will be the supported release line.
- **Security:** report vulnerabilities privately through GitHub, as described
  in the [security policy](https://github.com/agentjido/jidoka/blob/main/SECURITY.md),
  never in a public issue.

## Community and contributing

- [Join the Jido Discord](https://jido.run/discord)
- [Report an issue](https://github.com/agentjido/jidoka/issues)
- [Contributing](https://github.com/agentjido/jidoka/blob/main/CONTRIBUTING.md):
  development setup for Jidoka 1.0 on `main`

## License

[Apache-2.0](https://github.com/agentjido/jidoka/blob/main/LICENSE)
