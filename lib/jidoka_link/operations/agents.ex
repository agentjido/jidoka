defmodule JidokaLink.Operations.Agents do
  @moduledoc false

  alias Jido.Joi
  alias JidokaLink.Operation

  @schedules Joi.list(
               Joi.object(
                 %{
                   "id" => Joi.string() |> Joi.max(64) |> Joi.required(),
                   "cron" => Joi.string() |> Joi.max(128) |> Joi.required(),
                   "timezone" => Joi.string() |> Joi.max(64) |> Joi.optional(),
                   "prompt" => Joi.string() |> Joi.max(4_096) |> Joi.required()
                 },
                 unrecognized_keys: :error
               )
             )
             |> Joi.optional()

  @required_text Joi.string() |> Joi.min(1) |> Joi.required()
  @identity %{"id" => @required_text}

  @published [
    Operation.published(__ENV__, :get,
      id: "agents.get",
      kind: "query",
      version: 1,
      description: "Read the current Agent definition revision.",
      target: "id",
      facade: {:get, ["id"]},
      schema: Joi.object(%{"id" => @required_text}, unrecognized_keys: :error)
    ),
    Operation.published(__ENV__, :create,
      id: "agents.create",
      kind: "command",
      version: 1,
      description: "Create the first revision of a blank Agent definition.",
      target: "id",
      facade: {:create_blank, ["id", "name"]},
      schema:
        Joi.object(%{"id" => @required_text, "name" => @required_text}, unrecognized_keys: :error)
    ),
    Operation.published(__ENV__, :create_chat,
      id: "agents.create_chat",
      kind: "command",
      version: 1,
      description: "Save a basic chat Agent. Omit the model to use the Operator's model.",
      target: "id",
      schema:
        Joi.object(
          Map.merge(@identity, %{
            "name" => @required_text |> Joi.max(200),
            "prompt" => @required_text |> Joi.max(4_096),
            "schedules" => @schedules,
            "model" => Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.optional()
          }),
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :propose_chat,
      id: "agents.propose_chat",
      kind: "command",
      version: 1,
      description: "Draft a basic chat Agent for approval in the owner's private Operator Chat.",
      target: "room_id",
      schema:
        Joi.object(
          Map.merge(@identity, %{
            "room_id" => @required_text,
            "name" => @required_text |> Joi.max(200),
            "prompt" => @required_text |> Joi.max(4_096),
            "schedules" => @schedules,
            "model" => Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.optional()
          }),
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :inspect_chat,
      id: "agents.inspect_chat",
      kind: "query",
      version: 1,
      description:
        "Resolve a basic Agent by exact ID or name in the owner's private Operator Chat.",
      target: "room_id",
      schema:
        Joi.object(%{"room_id" => @required_text, "query" => @required_text |> Joi.max(200)},
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :propose_chat_revision,
      id: "agents.propose_chat_revision",
      kind: "command",
      version: 1,
      description:
        "Propose a reviewed change to a basic Agent. The owner must approve it in Chat.",
      target: "room_id",
      schema:
        Joi.object(
          %{
            "room_id" => @required_text,
            "id" => @required_text |> Joi.max(64),
            "expected_stream_version" => Joi.integer() |> Joi.min(1) |> Joi.required(),
            "failed_run_id" => Joi.string() |> Joi.min(36) |> Joi.max(36) |> Joi.optional(),
            "fields" =>
              Joi.object(
                %{
                  "name" => Joi.string() |> Joi.max(200) |> Joi.optional(),
                  "description" => Joi.string() |> Joi.max(500) |> Joi.optional(),
                  "model" => Joi.string() |> Joi.max(255) |> Joi.optional(),
                  "prompt" => Joi.string() |> Joi.max(4_096) |> Joi.optional(),
                  "schedules" => @schedules
                },
                unrecognized_keys: :error
              )
              |> Joi.required()
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :chat_schedules,
      id: "agents.chat_schedules",
      kind: "query",
      version: 1,
      description:
        "List Agent schedules, whether each is enabled, its next run, and its latest " <>
          "scheduled prompt and reply, from this private Operator Chat.",
      target: "room_id",
      schema:
        Joi.object(
          %{"room_id" => @required_text, "id" => Joi.string() |> Joi.max(64) |> Joi.optional()},
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :run_chat_test,
      id: "agents.run_chat_test",
      kind: "command",
      version: 1,
      description:
        "Send one input to a saved Agent in an isolated test from this private Operator Chat. " <>
          "Read the result with agents.chat_tests.",
      target: "room_id",
      schema:
        Joi.object(
          %{
            "room_id" => @required_text,
            "id" => @required_text |> Joi.max(64),
            "input" => @required_text |> Joi.max(4_000),
            "expected" => Joi.string() |> Joi.min(1) |> Joi.max(1_000) |> Joi.optional()
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :chat_tests,
      id: "agents.chat_tests",
      kind: "query",
      version: 1,
      description:
        "Read recent isolated tests, or one exact test, from this private Operator Chat.",
      target: "room_id",
      schema:
        Joi.object(
          %{
            "room_id" => @required_text,
            "run_id" => Joi.string() |> Joi.min(36) |> Joi.max(36) |> Joi.optional()
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :activate,
      id: "agents.activate",
      kind: "command",
      version: 1,
      description: "Start the exact saved Agent definition revision and wait until it is ready.",
      target: "id",
      schema:
        Joi.object(
          Map.put(@identity, "definition_version", Joi.integer() |> Joi.min(1) |> Joi.required()),
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :status,
      id: "agents.status",
      kind: "query",
      version: 1,
      description: "Read the saved revision and Runtime residency without starting the Agent.",
      target: "id",
      schema: Joi.object(@identity, unrecognized_keys: :error)
    ),
    Operation.published(__ENV__, :revise,
      id: "agents.revise",
      kind: "command",
      version: 1,
      description: "Save an Agent definition against an expected stream version.",
      target: "id",
      facade: {:revise, ["id", "document", "expected_stream_version"]},
      schema:
        Joi.object(
          %{
            "id" => @required_text,
            "document" => Joi.map(Joi.string(), Joi.any()) |> Joi.required(),
            "expected_stream_version" => Joi.integer() |> Joi.min(1) |> Joi.required()
          },
          unrecognized_keys: :error
        )
    )
  ]

  @operator_actions [
    :inspect_chat,
    :propose_chat_revision,
    :chat_tests,
    :run_chat_test,
    :chat_schedules
  ]

  @doc "Returns the registered Agent operations."
  def operations do
    [
      published: @published,
      local: [
        list: 0,
        list_runs: 2,
        subscribe_runs: 1,
        schedules: 1,
        set_schedule: 5,
        actions: 0,
        history: 1,
        create_document: 1,
        list_drafts: 2,
        edit_draft: 5,
        approve_draft: 4,
        rebase_chat_revision: 4,
        start_chat_test: 4,
        get_chat_test: 3,
        list_chat_tests: 3,
        start_test: 3,
        get_test: 3,
        test_profile: 2,
        editor: 2,
        revise_fields: 4,
        revise_test_profile: 4,
        restore: 3,
        test_action: 3,
        operator_id: 0
      ]
    ]
  end

  @doc "Dispatches a published Agent operation."
  def run(:get, %{"id" => id}, _grants), do: revision_result(Jidoka.get_agent_definition(id))

  def run(:create, input, _grants) do
    result =
      with {:ok, preview} <- Jidoka.preview_agent_definition({:new, input}) do
        Jidoka.create_agent(preview.document)
      end

    revision_result(result)
  end

  def run(:create_chat, input, _context) do
    case Jidoka.create_chat_agent(input) do
      {:ok, revision} ->
        {:ok, %{"id" => revision.id, "definition_version" => revision.definition_version}}

      {:error, _reason} = error ->
        revision_result(error)
    end
  end

  def run(:propose_chat, %{"room_id" => room} = fields, %{
        principal: {:agent, "operator"},
        operator_room_id: room
      }) do
    case Jidoka.propose_agent_draft(room, fields) do
      {:ok, draft} -> {:ok, %{"draft_id" => draft.id, "id" => draft.document["id"]}}
      {:error, _reason} = error -> revision_result(error)
    end
  end

  def run(:propose_chat, _input, _context), do: {:error, :forbidden}

  def run(action, %{"room_id" => room} = input, %{
        principal: {:agent, "operator"},
        operator_room_id: room
      })
      when action in @operator_actions,
      do: operator_authoring(action, room, input)

  def run(action, _input, _context)
      when action in @operator_actions,
      do: {:error, :forbidden}

  def run(:activate, %{"id" => id, "definition_version" => version}, _context) do
    if id == Jidoka.operator_id() do
      revision_result({:error, :reserved_agent})
    else
      runtime_result(id, Jidoka.activate_agent(id, definition_version: version))
    end
  end

  def run(:status, %{"id" => id}, _context),
    do: runtime_result(id, Jidoka.agent_runtime_status(id))

  def run(
        :revise,
        %{"id" => id, "document" => document, "expected_stream_version" => version},
        _grants
      ) do
    id
    |> Jidoka.revise_agent(document, expected_stream_version: version)
    |> revision_result()
  end

  @doc "Dispatches an in-process Agent operation."
  def local(:list), do: Jidoka.list_agent_definitions()
  def local(:operator_id), do: Jidoka.operator_id()
  def local(:actions), do: Jidoka.actions()

  def local({:list_runs, id, opts}) do
    with {:ok, %{sessions: sessions, next: next}} <- Jidoka.list_headless_sessions(id, opts) do
      runs =
        Enum.map(sessions, fn session ->
          %{
            session_id: session.id,
            agent_id: session.agent_id,
            turn_id: session.turn_id,
            status: session.status,
            updated_at: session.updated_at
          }
        end)

      {:ok, %{runs: runs, next: next}}
    end
  end

  def local({:subscribe_runs, id}), do: Jidoka.subscribe_agent_runs(id)
  def local({:schedules, owner}), do: Jidoka.agent_schedules(owner)

  def local({:set_schedule, owner, agent, schedule, enabled, version}),
    do: Jidoka.set_agent_schedule(owner, agent, schedule, enabled, version)

  def local({:history, id}), do: Jidoka.agent_definition_history(id)
  def local({:create_document, document}), do: Jidoka.create_agent(document)
  def local({:list_drafts, caller, room}), do: Jidoka.list_agent_drafts(caller, room)

  def local({:edit_draft, caller, room, id, version, fields}),
    do: Jidoka.edit_agent_draft(caller, room, id, version, fields)

  def local({:approve_draft, caller, room, id, version}),
    do: Jidoka.approve_agent_draft(caller, room, id, version)

  def local({:rebase_chat_revision, caller, room, id, version}),
    do: Jidoka.rebase_operator_revision(caller, room, id, version)

  def local({:start_chat_test, caller, room, agent, request}),
    do: Jidoka.start_operator_test(caller, room, agent, request)

  def local({:get_chat_test, caller, room, run}),
    do: Jidoka.get_operator_test(caller, room, run)

  def local({:list_chat_tests, caller, room, cursor}),
    do: Jidoka.list_operator_tests(caller, room, cursor)

  def local({:start_test, caller, agent, request}),
    do: Jidoka.start_agent_test(caller, agent, request)

  def local({:get_test, caller, agent, run}), do: Jidoka.get_agent_test(caller, agent, run)
  def local({:test_profile, caller, agent}), do: Jidoka.agent_test_profile(caller, agent)
  def local({:editor, caller, agent}), do: Jidoka.agent_editor(caller, agent)

  def local({:revise_fields, caller, agent, version, fields}),
    do: Jidoka.revise_agent_fields(caller, agent, version, fields)

  def local({:revise_test_profile, caller, agent, version, fields}),
    do: Jidoka.revise_agent_test_profile(caller, agent, version, fields)

  def local({:restore, id, revision, version}),
    do: Jidoka.restore_agent(id, revision, expected_stream_version: version)

  def local({:test_action, reference, input, state}),
    do: Jidoka.test_action(reference, input, state)

  defp revision_result({:ok, revision}) do
    result = %{
      "id" => revision.id,
      "document" => revision.document,
      "definition_version" => revision.definition_version,
      "stream_version" => revision.stream_version,
      "restored_from_definition_version" => Map.get(revision, :restored_from_definition_version),
      "created_at" => DateTime.to_iso8601(revision.created_at)
    }

    {:ok, Map.merge(result, revision |> Map.take([:code_owner]) |> string_keys())}
  end

  defp revision_result({:error, {:agent_stream_conflict, version}}) do
    {:error, %{"code" => "agent_stream_conflict", "current_stream_version" => version}}
  end

  defp revision_result({:error, %{code: :invalid_agent_definition, issues: issues}}) do
    {:error,
     %{
       "code" => "invalid_agent_definition",
       "issues" =>
         Enum.map(issues, fn issue ->
           %{"code" => to_string(issue.code), "path" => issue.path, "message" => issue.message}
         end)
     }}
  end

  defp revision_result({:error, code})
       when code in [
              :agent_not_found,
              :agent_already_exists,
              :agent_identity_mismatch,
              :code_owned_agent,
              :invalid_model,
              :model_required,
              :reserved_agent,
              :unsupported_test_agent,
              :test_run_not_found,
              :test_run_not_retryable,
              :invalid_test_input,
              :invalid_test_expectation,
              :no_revision_changes
            ] do
    {:error, %{"code" => Atom.to_string(code)}}
  end

  defp revision_result({:error, _reason}), do: {:error, %{"code" => "operation_failed"}}

  defp operator_authoring(:inspect_chat, room, %{"query" => query}) do
    case Jidoka.inspect_operator_agent(room, query) do
      {:ok, %{choices: choices}} -> {:ok, %{"choices" => Enum.map(choices, &string_keys/1)}}
      {:ok, %{agent: agent}} -> {:ok, %{"agent" => string_keys(agent)}}
      {:error, _reason} = error -> revision_result(error)
    end
  end

  defp operator_authoring(:propose_chat_revision, room, input) do
    case Jidoka.propose_operator_revision(
           room,
           input["id"],
           input["expected_stream_version"],
           input["fields"],
           input["failed_run_id"]
         ) do
      {:ok, draft} ->
        {:ok,
         %{"draft_id" => draft.id, "id" => draft.document["id"], "base" => draft.proposal["base"]}}

      {:error, _reason} = error ->
        revision_result(error)
    end
  end

  defp operator_authoring(:chat_schedules, room, input) do
    case Jidoka.operator_schedules(room) do
      {:ok, rows} ->
        schedules =
          for row <- rows, input["id"] in [nil, row.agent_id] do
            %{
              "agent_id" => row.agent_id,
              "schedule_id" => row.schedule["id"],
              "cron" => row.schedule["cron"],
              "prompt" => String.slice(row.schedule["prompt"] || "", 0, 200),
              "enabled" => row.enabled?,
              "next_due" => row.next_due && DateTime.to_iso8601(row.next_due),
              "failure" => row.failure,
              "recent" => row.recent
            }
          end

        {:ok, %{"schedules" => schedules}}

      {:error, _reason} = error ->
        revision_result(error)
    end
  end

  defp operator_authoring(:run_chat_test, room, input) do
    case Jidoka.run_operator_test(room, input["id"], input["input"], input["expected"]) do
      {:ok, run} -> {:ok, %{"test" => chat_test_summary(run)}}
      {:error, _reason} = error -> revision_result(error)
    end
  end

  defp operator_authoring(:chat_tests, room, input) do
    case Jidoka.operator_test_results(room, input["run_id"]) do
      {:ok, %{tests: tests}} ->
        {:ok, %{"tests" => tests |> Enum.take(5) |> Enum.map(&chat_test_summary/1)}}

      {:ok, %{id: _} = run} ->
        fields =
          Map.new(
            [input: 400, expectation: 400, output: 1_500],
            fn {field, limit} ->
              {Atom.to_string(field), String.slice(Map.get(run, field) || "", 0, limit)}
            end
          )

        {:ok, %{"test" => Map.merge(chat_test_summary(run), fields)}}

      {:error, _reason} = error ->
        revision_result(error)
    end
  end

  defp chat_test_summary(run) do
    run
    |> Map.take([:id, :agent_id, :revision, :model, :status, :stage, :reason, :rerun_of])
    |> Map.update!(:status, &Atom.to_string/1)
    |> Map.update(:stage, nil, &Atom.to_string/1)
    |> string_keys()
  end

  defp string_keys(map), do: Map.new(map, fn {key, value} -> {Atom.to_string(key), value} end)

  defp runtime_result(id, {:ok, %{residency: residency} = status}) do
    result =
      status
      |> Map.take([:definition_version, :saved_definition_version])
      |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
      |> Map.merge(%{"id" => id, "residency" => Atom.to_string(residency)})

    {:ok, result}
  end

  defp runtime_result(_id, {:error, reason})
       when reason in [
              :agent_not_found,
              :agent_definition_version_not_found,
              :code_agent_not_declared,
              :code_agent_revision_not_current,
              :instance_revision_conflict,
              :runtime_status_unavailable,
              :activation_timeout,
              :timeout
            ],
       do: {:error, %{"code" => Atom.to_string(reason)}}

  defp runtime_result(_id, {:error, {:code_agent_checkpoint_conflict, id, version}}),
    do:
      {:error,
       %{"code" => "code_agent_checkpoint_conflict", "id" => id, "definition_version" => version}}

  defp runtime_result(_id, {:error, _reason}), do: {:error, %{"code" => "operation_failed"}}
end
