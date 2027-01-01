defmodule Jidoka.Agents do
  use Boundary,
    deps: [Jidoka.{Chat, Realm, Repo, Storage}],
    exports: [Actions.RunLua, Declarations]

  @moduledoc "Defines and stores versioned Agent documents and their trusted capability references."

  alias Jido.Codec.Value
  alias Jidoka.Agents.{Builder, Catalog, Declarations, Definition, DraftStore, Operator, Store}

  @operator_id "operator"
  @builtin_templates %{"builder" => Builder}
  @operator_base_version 1
  @operator_schedules [
    %{
      "id" => "status-check",
      "cron" => "*/5 * * * *",
      "prompt" => "Check the Jidoka system for work that needs attention. Give a short report."
    }
  ]

  @doc "Returns the reserved ID of the built-in Operator."
  def operator_id, do: @operator_id

  @doc false
  # Processes that built-in Agents need while the Runtime is up.
  def runtime_children, do: [Builder.Guests]

  @doc """
  Returns the built-in Agent templates that this Jidoka declares.

  List the IDs to enable in `config :jidoka, :builtin_templates`. The
  default is none. Every built-in ID stays reserved when it is disabled.
  """
  @spec builtin_templates() :: %{String.t() => module()}
  def builtin_templates do
    Map.take(@builtin_templates, Application.get_env(:jidoka, :builtin_templates, []))
  end

  @doc "Checks whether an ID belongs to the Operator or a built-in template."
  def reserved_id?(id), do: id == @operator_id or is_map_key(@builtin_templates, id)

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
        {:error, :agent_already_exists} ->
          {:error, :operator_conflict}

        {:ok, _revision} = result ->
          # A built-in template waits for the Operator's model.
          _ = Declarations.sync_builtins()
          result

        result ->
          result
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

  def runtime_revision(id) do
    case get(id) do
      {:ok, %{code_owner: _owner}} = result ->
        if Declarations.module_for(id), do: result, else: {:error, :code_agent_not_declared}

      result ->
        result
    end
  end

  @doc false
  def code_agent_declared?(id), do: Declarations.module_for(id) != nil

  @doc """
  Lists the reasoning Flows whose current code can read Agent state saved by
  earlier releases. Review this list when one of these modules changes how it
  reads saved state.
  """
  def reviewed_reasoning_flows, do: [Jido.AI.Reasoning.ReAct, Operator.Reasoning]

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

  @doc """
  Saves a built-in template's model and reasoning effort in a new definition
  revision. Existing instances keep the revision they were created with.
  """
  def configure_template_model(id, model, effort)
      when is_binary(model) and effort in [:none, :minimal, :low, :medium, :high, :xhigh, :max] do
    with {:ok, reference} <- LLMDB.parse(model),
         options = Map.put(template_options(id), "reasoning_effort", Atom.to_string(effort)),
         config = %{"model" => LLMDB.format(reference), "options" => options},
         :ok <- Declarations.configure_model(id, config) do
      get(id)
    end
  end

  def configure_template_model(_id, _model, _effort), do: {:error, :invalid_model_configuration}

  defp template_options(id) do
    with {:ok, %{code_owner: "jidoka", document: document}} <- get(id),
         %{"options" => %{} = options} <- Definition.model_config(document) do
      options
    else
      _unavailable -> %{}
    end
  end

  @doc "Reads the saved Operator revision and the settings from its setup revision."
  def operator_version do
    with {:ok, current} <- operator(),
         {:ok, base} <- operator_base(),
         {:ok, document, _} <- operator_base_document(base) do
      {:ok,
       %{
         saved: operator_version_info(current),
         base: operator_version_info(base),
         at_base?: current.document == document
       }}
    end
  end

  @doc "Saves the bundled Operator definition with the original setup settings."
  def reset_operator(expected_stream_version) do
    with {:ok, expected} <- expected_version(expected_stream_version: expected_stream_version),
         {:ok, _current} <- operator(),
         {:ok, base} <- operator_base(),
         {:ok, document, _} <- operator_base_document(base) do
      Store.revise(@operator_id, document, expected, base.definition_version)
    end
  end

  defp operator_base do
    with {:ok, revision} <- Store.revision(@operator_id, @operator_base_version) do
      if Operator.document?(revision.document),
        do: {:ok, revision},
        else: {:error, :operator_conflict}
    end
  end

  defp operator_base_document(base) do
    case Definition.model_config(base.document) do
      %{} = config -> operator_document(base.document["name"], config)
      nil -> {:error, :agent_definition_unavailable}
    end
  end

  defp operator_version_info(revision) do
    config = Definition.model_config(revision.document) || %{}

    revision
    |> Map.take([:definition_version, :stream_version, :restored_from_definition_version])
    |> Map.merge(%{
      model: config["model"],
      reasoning_effort: get_in(config, ["options", "reasoning_effort"])
    })
  end

  defp revise_operator(revision, model_config) do
    fields = Map.put(model_config, "schedules", declared_schedules(revision.document))

    with {:ok, document, _} <- operator_document(revision.document["name"], fields) do
      Store.revise(@operator_id, document, revision.stream_version)
    end
  end

  defp operator_document(name, model_config) do
    Definition.from_definition(
      @operator_id,
      Jido.Agent.definition(Operator),
      model_config |> Map.put("name", name) |> Map.put_new("schedules", @operator_schedules),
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
          optional(:inference_connection_id) => String.t(),
          optional(:code_owner) => String.t(),
          optional(:code_module) => String.t(),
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
         :ok <- Store.require_editable(revision),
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
    with {:ok, preview} <- preview_chat(fields), do: create(preview.document)
  end

  def create_chat(_fields), do: {:error, :invalid_input}

  @doc false
  def propose_chat(owner, room, fields) do
    with {:ok, preview} <- preview_chat(fields),
         do: DraftStore.insert(owner, room, preview.document)
  end

  @doc false
  def edit_chat_draft(owner, room, id, version, fields) do
    with {:ok, preview} <- preview_chat(fields),
         do: DraftStore.update(owner, room, id, version, preview.document)
  end

  @doc false
  defdelegate list_chat_drafts(owner, room), to: DraftStore, as: :list

  @doc false
  defdelegate approve_chat_draft(owner, room, id, version), to: DraftStore, as: :approve

  @doc false
  def resolve_chat_agent(query) when is_binary(query) do
    query = String.trim(query)

    with {:ok, definitions} <- list() do
      matches = Enum.reject(definitions, &(&1.id == @operator_id))

      case Enum.find(matches, &(&1.id == query)) do
        nil ->
          name = String.downcase(query)

          matches
          |> Enum.filter(&(String.downcase(&1.document["name"]) == name))
          |> resolved_agent()

        id_match ->
          resolved_agent([id_match])
      end
    end
  end

  def resolve_chat_agent(_query), do: {:error, :invalid_input}

  defp resolved_agent([revision]) do
    with {:ok, _profile} <- test_profile(revision.document) do
      agent = %{
        id: revision.id,
        # An explicit empty list tells the Operator there is nothing to preserve.
        fields: revision.document |> Definition.editor_fields() |> Map.put_new("schedules", []),
        saved_revision: revision.definition_version
      }

      {:ok, %{agent: agent}}
    end
  end

  defp resolved_agent([]), do: {:error, :agent_not_found}

  defp resolved_agent(matches) do
    choices = Enum.map(Enum.take(matches, 20), &%{id: &1.id, name: &1.document["name"]})
    {:ok, %{choices: choices}}
  end

  @doc false
  def propose_chat_revision(owner, room, id, base, fields, run) do
    with {:ok, document, proposal} <- revision_proposal(id, base, fields, run) do
      DraftStore.insert(owner, room, document, proposal)
    end
  end

  @doc false
  def rebase_chat_revision(owner, room, id, version) do
    with {:ok, agent, proposal} <- DraftStore.revision_proposal(owner, room, id, version),
         {:ok, head} <- get(agent),
         fields = Map.new(proposal["changes"], fn {field, change} -> {field, change["after"]} end),
         {:ok, document, updated} <-
           revision_proposal(agent, head.stream_version, fields, proposal["run_id"]) do
      DraftStore.rebase(
        owner,
        room,
        id,
        version,
        document,
        Map.put(updated, "rerun_id", proposal["rerun_id"])
      )
    end
  end

  defp revision_proposal(id, base, fields, run) do
    with :ok <- authorable_id(id),
         {:ok, revision} <- get(id),
         :ok <- Store.require_editable(revision),
         :ok <- require_stream_version(revision, base),
         {:ok, _profile} <- test_profile(revision.document),
         {:ok, document, _capabilities} <-
           Definition.edit_fields(revision.document, fields, Catalog.open()),
         {:ok, _profile} <- test_profile(document) do
      before = Definition.editor_fields(revision.document)
      after_edit = Definition.editor_fields(document)

      changes =
        for {field, value} <- after_edit, value != before[field], into: %{} do
          {field, %{"before" => before[field], "after" => value}}
        end

      proposal = %{
        "base" => base,
        "changes" => changes,
        "run_id" => run,
        "rerun_id" => run && Jido.Id.uuid7()
      }

      if map_size(changes) == 0,
        do: {:error, :no_revision_changes},
        else: {:ok, document, proposal}
    end
  end

  defp require_stream_version(%{stream_version: version}, version), do: :ok

  defp require_stream_version(%{stream_version: current}, _expected),
    do: {:error, {:agent_stream_conflict, current}}

  defp preview_chat(%{"id" => id, "name" => name, "prompt" => prompt} = fields)
       when is_binary(id) and is_binary(name) and byte_size(name) in 1..200 and
              is_binary(prompt) and byte_size(prompt) in 1..4096 do
    with {:ok, model} <- chat_model(Map.get(fields, "model")),
         input =
           Map.merge(Map.take(fields, ~w(id name prompt schedules)), %{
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
         {:ok, preview} <- preview({:new, input}),
         :ok <- authorable_document(preview.document) do
      {:ok, preview}
    end
  end

  defp preview_chat(_fields), do: {:error, :invalid_input}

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

  def editor(id) do
    with :ok <- authorable_id(id),
         {:ok, revision} <- get(id),
         :ok <- Store.require_editable(revision) do
      {:ok,
       %{
         definition_version: revision.definition_version,
         stream_version: revision.stream_version,
         fields: editor_fields(revision)
       }}
    end
  end

  defp editor_fields(revision) do
    fields = Definition.editor_fields(revision.document)

    case Map.get(revision, :inference_connection_id) do
      nil -> fields
      id -> Map.put(fields, "inference_connection_id", id)
    end
  end

  def revise_fields(id, version, fields, account \\ :keep) do
    with {:ok, id} <- Definition.identity(id),
         :ok <- authorable_id(id),
         {:ok, expected} <- expected_version(expected_stream_version: version),
         {:ok, base} <- Store.revision(id, expected),
         :ok <- Store.require_editable(base),
         {:ok, document, _capabilities} <-
           Definition.edit_fields(base.document, fields, Catalog.open()),
         :ok <- same_identity(id, document["id"]),
         :ok <- authorable_document(document),
         {:ok, connection} <- connection_id(account, base, document) do
      Store.revise(id, document, expected, nil, connection)
    end
  end

  defp connection_id(:keep, %{inference_connection_id: id, document: old}, document) do
    connection_id(%{id: id, model: Definition.editor_fields(old)["model"]}, nil, document)
  end

  defp connection_id(%{id: id, model: model}, _, document) do
    if Definition.editor_fields(document)["model"] == model,
      do: {:ok, id},
      else: {:error, :inference_connection_denied}
  end

  defp connection_id(_, _, _), do: {:ok, nil}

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
      catalog = Catalog.open()
      encoded = current_code_reference(revision, catalog)

      case Definition.decode(encoded, catalog) do
        {:ok, definition} -> {:ok, definition}
        {:error, _} -> {:error, :agent_definition_unavailable}
      end
    end
  end

  def load_definition(_id, _version), do: {:error, :invalid_agent_definition_version}

  @doc """
  Resolves the exact catalog references of a saved template. An instance must
  never substitute the current code reference or write a new revision.
  """
  @spec instance_revision(String.t(), pos_integer()) ::
          {:ok, revision(), Jido.Agent.definition()} | {:error, term()}
  def instance_revision(id, version) when is_integer(version) and version > 0 do
    with {:ok, id} <- Definition.identity(id),
         {:ok, revision} <- Store.revision(id, version),
         true <- declared_template?(revision),
         {:ok, definition} <- Definition.decode(revision.document["definition"], Catalog.open()) do
      {:ok, revision, definition}
    else
      {:error, :agent_definition_version_not_found} = error -> error
      {:error, :agent_storage_error} = error -> error
      _ -> {:error, {:incompatible_definition, id, version}}
    end
  end

  def instance_revision(_, _), do: {:error, :invalid_agent_definition_version}

  defp declared_template?(%{id: id, code_module: name}) do
    module = Declarations.module_for(id)
    not is_nil(module) and Atom.to_string(module) == name
  end

  defp declared_template?(_), do: true

  defp current_code_reference(%{id: id, document: document, code_module: name}, catalog) do
    encoded = document["definition"]

    # The DSL catalog version can advance while the registered module stays the same.
    with module when not is_nil(module) <- Declarations.module_for(id),
         true <- Atom.to_string(module) == name,
         {:ok, {ref, version}} <- Jido.Catalog.reference(catalog.registry, module) do
      put_in(encoded, ["definition", "module"], %{"id" => ref, "vsn" => version})
    else
      _unavailable -> encoded
    end
  end

  defp current_code_reference(revision, _catalog), do: revision.document["definition"]

  @doc false
  def test_profile(
        %{
          "id" => id,
          "name" => name,
          "definition" => %{"definition" => %{"plugins" => [plugin]}} = definition
        } = document
      ) do
    with %{"data" => %{"tools" => []}} <- plugin,
         %{"instructions" => prompt, "model" => model} <- Definition.ai_config(document),
         {:ok, %{document: %{"definition" => ^definition}}} <-
           preview_chat(%{"id" => id, "name" => name, "prompt" => prompt, "model" => model}) do
      {:ok, %{prompt: prompt, model: model}}
    else
      _unsupported -> {:error, :unsupported_test_agent}
    end
  end

  def test_profile(_document), do: {:error, :unsupported_test_agent}

  @doc "Lists the current Agent definitions."
  def list, do: Store.list()

  @doc false
  def declared_schedules(%{"id" => @operator_id} = document),
    do: Map.get(document, "schedules", @operator_schedules)

  def declared_schedules(document), do: Map.get(document, "schedules", [])

  @doc "Counts saved Agents and definition revisions."
  defdelegate definition_counts(), to: Store

  @doc "Lists the saved revisions of an Agent definition."
  def history(id) do
    with {:ok, id} <- Definition.identity(id), do: Store.history(id)
  end

  @doc "Reads the document and effective capability references for an exact revision."
  def inspection_revision(id, version) when is_integer(version) and version > 0 do
    with {:ok, id} <- Definition.identity(id),
         {:ok, revision} <- Store.revision(id, version) do
      encoded = revision.document["definition"]
      catalog = Catalog.open()
      plugins = get_in(encoded, ["definition", "plugins"])

      result = %{
        version: revision.definition_version,
        model: Definition.model_config(revision.document),
        capabilities: Definition.effective(encoded, catalog),
        name: revision.document["name"],
        plugins: Enum.map(plugins, & &1["provider"]),
        realm_plugins: revision_realm_plugins(plugins, catalog.registry)
      }

      {:ok, result}
    end
  end

  defp revision_realm_plugins(plugins, registry) do
    for %{"provider" => %{"id" => provider}, "data" => data} <- plugins,
        {:ok, %{} = config} <- [Value.decode(data, registry)],
        realms when is_list(realms) <- [config[:realms] || config["realms"]],
        %{} = realm <- realms do
      %{
        plugin: provider,
        name: realm[:name] || realm["name"],
        profile: realm[:profile] || realm["profile"]
      }
    end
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

  defp authorable_id(id) when id == @operator_id or is_map_key(@builtin_templates, id),
    do: {:error, :reserved_agent}

  defp authorable_id(_id), do: :ok

  defp authorable_document(document) do
    if Operator.document?(document),
      do: {:error, :reserved_agent},
      else: authorable_id(document["id"])
  end
end
