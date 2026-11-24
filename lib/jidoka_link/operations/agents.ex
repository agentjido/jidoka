defmodule JidokaLink.Operations.Agents do
  @moduledoc false

  alias Jido.Joi
  alias JidokaLink.Operation

  @required_text Joi.string() |> Joi.min(1) |> Joi.required()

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

  def run(:get, %{"id" => id}, _grants), do: revision_result(Jidoka.get_agent_definition(id))

  def run(:create, input, _grants) do
    result =
      with {:ok, preview} <- Jidoka.preview_agent_definition({:new, input}) do
        Jidoka.create_agent(preview.document)
      end

    revision_result(result)
  end

  def run(
        :revise,
        %{"id" => id, "document" => document, "expected_stream_version" => version},
        _grants
      ) do
    id
    |> Jidoka.revise_agent(document, expected_stream_version: version)
    |> revision_result()
  end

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
              :reserved_agent
            ] do
    {:error, %{"code" => Atom.to_string(code)}}
  end

  defp revision_result({:error, _reason}), do: {:error, %{"code" => "operation_failed"}}
end
