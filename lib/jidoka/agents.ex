defmodule Jidoka.Agents do
  use Boundary, deps: [Jidoka.{Chat, Realm, Repo, Storage}]

  @moduledoc "Defines and stores versioned Agent documents and their trusted capability references."

  alias Jidoka.Agents.{Catalog, Definition, Operator, Store}

  @operator_id "operator"

  @doc "Returns the reserved ID of the built-in Operator."
  def operator_id, do: @operator_id

  @doc "Returns the saved Operator revision."
  def operator do
    with {:ok, revision} <- get(@operator_id) do
      if Operator.document?(revision.document),
        do: {:ok, revision},
        else: {:error, :operator_conflict}
    end
  end

  @doc "Stores the first Operator revision from its code definition."
  def install_operator(name, model) do
    with {:ok, document, _} <- operator_document(name, %{"model" => model}) do
      case Store.create(document) do
        {:error, :agent_already_exists} -> {:error, :operator_conflict}
        result -> result
      end
    end
  end

  @doc "Gets the current revision for execution and saves changes to the built-in Operator."
  def runtime_revision(@operator_id) do
    with {:ok, revision} <- operator(),
         %{} = model_config <- Definition.model_config(revision.document) do
      revise_operator(revision, model_config)
    else
      nil -> {:error, :agent_definition_unavailable}
      {:error, _reason} = error -> error
    end
  end

  def runtime_revision(id), do: get(id)

  @doc "Saves the Operator's model and reasoning effort in a new definition revision."
  def configure_operator_model(model, effort)
      when is_binary(model) and effort in [:none, :minimal, :low, :medium, :high, :xhigh, :max] do
    with {:ok, reference} <- LLMDB.parse(model),
         {:ok, revision} <- operator() do
      model_config = Definition.model_config(revision.document) || %{}

      options =
        model_config
        |> Map.get("options", %{})
        |> Map.put("reasoning_effort", Atom.to_string(effort))

      revise_operator(revision, %{"model" => LLMDB.format(reference), "options" => options})
    end
  end

  def configure_operator_model(_model, _effort), do: {:error, :invalid_model_configuration}

  defp revise_operator(revision, model_config) do
    with {:ok, document, _} <- operator_document(revision.document["name"], model_config) do
      Store.revise(@operator_id, document, revision.stream_version)
    end
  end

  defp operator_document(name, model_config) do
    Definition.from_definition(
      @operator_id,
      Jido.Agent.definition(Operator),
      Map.put(model_config, "name", name),
      Catalog.open()
    )
  end

  @type capability_reference ::
          String.t()
          | {String.t(), pos_integer()}
          | %{required(:id) => String.t(), required(:vsn) => pos_integer()}
          | %{required(String.t()) => String.t() | pos_integer()}

  @type authoring_page :: %{
          items: [map()],
          limit: pos_integer(),
          offset: non_neg_integer(),
          total: non_neg_integer(),
          next_offset: non_neg_integer() | nil
        }

  @type revision :: %{
          required(:id) => String.t(),
          required(:document) => map(),
          required(:stream_version) => pos_integer(),
          required(:definition_version) => pos_integer(),
          required(:created_at) => DateTime.t(),
          optional(:restored_from_definition_version) => pos_integer()
        }

  defdelegate authoring_options(params, model_ids), to: Catalog, as: :search

  @doc "Lists the capabilities in the trusted catalog."
  def capabilities, do: Catalog.open() |> Catalog.list()

  @doc "Lists the Actions available to Agent authors."
  def actions, do: Enum.filter(capabilities(), &(&1["kind"] == "action"))

  @doc "Gets a capability by its catalog reference."
  def capability(reference) do
    with {:ok, entry} <- Catalog.find(Catalog.open(), reference), do: {:ok, Catalog.public(entry)}
  end

  @doc "Checks whether a capability can run in this instance."
  def capability_readiness(reference) do
    with {:ok, entry} <- Catalog.find(Catalog.open(), reference),
         do: {:ok, Catalog.readiness(entry)}
  end

  @doc "Runs an Action marked as testable in the workbench."
  def test_action(reference, input, state),
    do: Catalog.test_action(Catalog.open(), reference, input, state)

  @doc "Prepares an Agent definition preview without saving it."
  def preview({:new, fields}) do
    with {:ok, document, capabilities} <- Definition.new(fields, Catalog.open()) do
      {:ok, preview_result(document, capabilities)}
    end
  end

  def preview({:document, input}) do
    with {:ok, document, capabilities} <- Definition.validate(input, Catalog.open()) do
      {:ok, preview_result(document, capabilities)}
    end
  end

  def preview({:edit, id, fields}) do
    with {:ok, revision} <- get(id),
         {:ok, document, capabilities} <-
           Definition.edit(revision.document, fields, Catalog.open()) do
      {:ok, preview_result(document, capabilities, revision)}
    end
  end

  def preview(_request) do
    {:error,
     %{
       code: :invalid_agent_definition,
       issues: [%{path: [], code: :invalid_preview, message: "Select a valid preview operation."}]
     }}
  end

  @doc "Saves the first revision of an Agent definition."
  def create(input) do
    with {:ok, document, _capabilities} <- Definition.validate(input, Catalog.open()),
         :ok <- authorable_document(document) do
      Store.create(document)
    end
  end

  @doc "Stores a basic chat Agent with the selected model or the Operator's configured model."
  def create_chat(%{"id" => _, "name" => _, "prompt" => _} = fields) do
    with {:ok, model} <- chat_model(Map.get(fields, "model")),
         input =
           Map.merge(Map.take(fields, ~w(id name prompt)), %{
             "model" => model,
             "plugins" => [
               %{
                 "ref" => %{"id" => "jido.ai/agent", "vsn" => 1},
                 "config" => %{
                   "reasoning" => %{"id" => "jido.ai/reasoning/react", "vsn" => 1},
                   "config" => %{},
                   "tools" => []
                 }
               }
             ]
           }),
         {:ok, preview} <- preview({:new, input}) do
      create(preview.document)
    end
  end

  def create_chat(_fields), do: {:error, :invalid_input}

  defp chat_model(nil) do
    with {:ok, revision} <- operator(),
         %{"model" => model} <- Definition.model_config(revision.document) do
      {:ok, model}
    else
      _unavailable -> {:error, :model_required}
    end
  end

  defp chat_model(model) when is_binary(model) do
    case LLMDB.parse(model) do
      {:ok, reference} -> {:ok, LLMDB.format(reference)}
      {:error, _reason} -> {:error, :invalid_model}
    end
  end

  defp chat_model(_model), do: {:error, :invalid_model}

  @doc "Saves a new revision against an expected stream version."
  def revise(id, input, opts) do
    with :ok <- authorable_id(id),
         {:ok, expected} <- expected_version(opts),
         {:ok, document, _capabilities} <- Definition.validate(input, Catalog.open()),
         :ok <- same_identity(id, document["id"]),
         :ok <- authorable_document(document) do
      Store.revise(id, document, expected)
    end
  end

  @doc "Saves a prior definition as a new revision."
  def restore(id, version, opts) when is_integer(version) and version > 0 do
    with {:ok, id} <- Definition.identity(id),
         :ok <- authorable_id(id),
         {:ok, expected} <- expected_version(opts),
         {:ok, _} <- Store.head(id) do
      Store.restore(id, version, expected)
    end
  end

  def restore(_id, _version, _opts), do: {:error, :invalid_agent_definition_version}

  @doc "Gets the current revision of an Agent definition."
  def get(id) do
    with {:ok, id} <- Definition.identity(id), do: Store.head(id)
  end

  @doc "Loads one exact saved revision as a trusted Jido definition."
  @spec load_definition(String.t(), pos_integer()) ::
          {:ok, Jido.Agent.definition()} | {:error, term()}
  def load_definition(id, version) when is_integer(version) and version > 0 do
    with {:ok, id} <- Definition.identity(id),
         {:ok, revision} <- Store.revision(id, version) do
      case Definition.decode(revision.document["definition"], Catalog.open()) do
        {:ok, definition} -> {:ok, definition}
        {:error, _} -> {:error, :agent_definition_unavailable}
      end
    end
  end

  def load_definition(_id, _version), do: {:error, :invalid_agent_definition_version}

  @doc "Lists the current Agent definitions."
  def list, do: Store.list()

  @doc "Lists the saved revisions of an Agent definition."
  def history(id) do
    with {:ok, id} <- Definition.identity(id), do: Store.history(id)
  end

  defp preview_result(document, capabilities, revision \\ nil) do
    %{
      document: document,
      effective_capabilities: capabilities,
      base_stream_version: revision && revision.stream_version,
      changed_fields: Definition.change_paths(revision && revision.document, document)
    }
  end

  defp expected_version(expected_stream_version: version)
       when is_integer(version) and version > 0,
       do: {:ok, version}

  defp expected_version(_opts), do: {:error, :invalid_expected_stream_version}

  defp same_identity(id, id), do: :ok
  defp same_identity(_id, _document_id), do: {:error, :agent_identity_mismatch}

  defp authorable_id(@operator_id), do: {:error, :reserved_agent}
  defp authorable_id(_id), do: :ok

  defp authorable_document(document) do
    if Operator.document?(document),
      do: {:error, :reserved_agent},
      else: authorable_id(document["id"])
  end
end
