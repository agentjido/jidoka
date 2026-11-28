defmodule JidokaLink.Operations.Agents do
  @moduledoc false

  alias Jido.Joi
  alias JidokaLink.Operation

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
            "model" => Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.optional()
          }),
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

  @doc "Returns the registered Agent operations."
  def operations do
    [
      published: @published,
      local: [
        list: 0,
        actions: 0,
        history: 1,
        create_document: 1,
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
  def local({:history, id}), do: Jidoka.agent_definition_history(id)
  def local({:create_document, document}), do: Jidoka.create_agent(document)

  def local({:restore, id, revision, version}),
    do: Jidoka.restore_agent(id, revision, expected_stream_version: version)

  def local({:test_action, reference, input, state}),
    do: Jidoka.test_action(reference, input, state)

  defp revision_result({:ok, revision}) do
    {:ok,
     %{
       "id" => revision.id,
       "document" => revision.document,
       "definition_version" => revision.definition_version,
       "stream_version" => revision.stream_version,
       "restored_from_definition_version" => Map.get(revision, :restored_from_definition_version),
       "created_at" => DateTime.to_iso8601(revision.created_at)
     }}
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
              :invalid_model,
              :model_required,
              :reserved_agent
            ] do
    {:error, %{"code" => Atom.to_string(code)}}
  end

  defp revision_result({:error, _reason}), do: {:error, %{"code" => "operation_failed"}}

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
              :instance_revision_conflict,
              :runtime_status_unavailable,
              :activation_timeout,
              :timeout
            ],
       do: {:error, %{"code" => Atom.to_string(reason)}}

  defp runtime_result(_id, {:error, _reason}), do: {:error, %{"code" => "operation_failed"}}
end
