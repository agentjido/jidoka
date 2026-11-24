defmodule Jidoka.Agents do
  use Boundary, deps: [Jidoka.{Chat, Repo, Storage}]

  @moduledoc "Defines and stores versioned Agent documents and their trusted capability references."

  alias Jidoka.Agents.{Catalog, Definition, Store}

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

  def capabilities, do: Catalog.open() |> Catalog.list()
  def actions, do: Enum.filter(capabilities(), &(&1["kind"] == "action"))

  def capability(reference) do
    with {:ok, entry} <- Catalog.find(Catalog.open(), reference), do: {:ok, Catalog.public(entry)}
  end

  def capability_readiness(reference) do
    with {:ok, entry} <- Catalog.find(Catalog.open(), reference),
         do: {:ok, Catalog.readiness(entry)}
  end

  def test_action(reference, input, state),
    do: Catalog.test_action(Catalog.open(), reference, input, state)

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

  def create(input) do
    with {:ok, document, _capabilities} <- Definition.validate(input, Catalog.open()) do
      Store.create(document)
    end
  end

  def revise(id, input, opts) do
    with {:ok, expected} <- expected_version(opts),
         {:ok, document, _capabilities} <- Definition.validate(input, Catalog.open()),
         :ok <- same_identity(id, document["id"]) do
      Store.revise(id, document, expected)
    end
  end

  def restore(id, version, opts) when is_integer(version) and version > 0 do
    with {:ok, id} <- Definition.identity(id),
         {:ok, expected} <- expected_version(opts),
         {:ok, _} <- Store.head(id) do
      Store.restore(id, version, expected)
    end
  end

  def restore(_id, _version, _opts), do: {:error, :invalid_agent_definition_version}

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

  def list, do: Store.list()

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
end
