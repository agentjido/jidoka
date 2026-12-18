defmodule Jidoka.Agents.Declarations do
  @moduledoc false
  use GenServer

  alias Jido.Agent
  alias Jido.Catalog.Manifest
  alias Jidoka.Agents
  alias Jidoka.Agents.{Catalog, Definition, Store}

  def start_link(host), do: GenServer.start_link(__MODULE__, host, name: __MODULE__)

  def entries, do: read(:entries, [])
  def module_for(id), do: read({:module, id}, nil)

  @impl true
  def init({host, otp_app}) do
    owner = Atom.to_string(otp_app)

    with {:ok, modules} <- validate(host.agents()),
         {:ok, entries} <- manifests(modules, otp_app),
         {:ok, catalog} <- open_catalog(entries),
         {:ok, changes} <- plan(modules, owner, catalog),
         :ok <- Store.write_declarations(owner, changes) do
      {:ok, %{entries: entries, modules: modules}}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_call(:entries, _from, state), do: {:reply, state.entries, state}

  def handle_call({:module, id}, _from, state),
    do: {:reply, Map.get(state.modules, id), state}

  defp read(request, fallback) do
    case Process.whereis(__MODULE__) do
      nil -> fallback
      pid -> GenServer.call(pid, request)
    end
  catch
    :exit, {:noproc, _call} -> fallback
    :exit, {:shutdown, _call} -> fallback
  end

  defp validate(declarations) when is_list(declarations) and is_integer(length(declarations)) do
    Enum.reduce_while(declarations, {:ok, %{}}, fn
      {id, module}, {:ok, modules} when is_binary(id) and is_atom(module) ->
        case validate_entry(id, module, modules) do
          :ok -> {:cont, {:ok, Map.put(modules, id, module)}}
          {:error, reason} -> {:halt, {:error, {:invalid_agent_declaration, id, reason}}}
        end

      _entry, _acc ->
        {:halt, {:error, {:invalid_agent_declarations, :expected_id_and_module}}}
    end)
  end

  defp validate(_declarations), do: {:error, {:invalid_agent_declarations, :expected_list}}

  defp validate_entry(id, module, modules) do
    cond do
      not match?({:ok, _}, Definition.identity(id)) ->
        {:error, :invalid_agent_id}

      id == Agents.operator_id() ->
        {:error, :reserved_agent}

      Map.has_key?(modules, id) ->
        {:error, :duplicate_agent_id}

      not Code.ensure_loaded?(module) ->
        {:error, :agent_module_unavailable}

      not function_exported?(module, :__jido_catalog_manifest__, 0) ->
        {:error, :expected_jido_agent}

      true ->
        :ok
    end
  end

  defp manifests(modules, otp_app) do
    modules
    |> Map.values()
    |> Enum.uniq()
    |> Enum.reduce_while({:ok, []}, fn module, {:ok, entries} ->
      case Manifest.new(module, otp_app, module.__jido_catalog_manifest__()) do
        {:ok, manifest} -> {:cont, {:ok, manifest.entries ++ entries}}
        {:error, reason} -> {:halt, {:error, {:invalid_agent_manifest, module, reason}}}
      end
    end)
  end

  defp open_catalog(entries) do
    {:ok, Catalog.open(entries)}
  rescue
    error in ArgumentError -> {:error, {:invalid_agent_catalog, Exception.message(error)}}
  end

  defp plan(modules, owner, catalog) do
    Enum.reduce_while(modules, {:ok, []}, fn {id, module}, result ->
      with {:ok, document} <- code_document(id, module, catalog),
           {:ok, change} <- next_revision(id, document, owner, module, catalog) do
        collect_revision(change, module, result)
      else
        {:error, reason} -> {:halt, {:error, {:agent_declaration_failed, id, reason}}}
      end
    end)
  end

  defp collect_revision(nil, _module, result), do: {:cont, result}

  defp collect_revision({id, version, document}, module, {:ok, changes}) do
    {:cont, {:ok, [{id, version, document, module} | changes]}}
  end

  defp code_document(id, module, catalog) do
    with definition <- Agent.definition(module),
         {:ok, document, _capabilities} <-
           Definition.from_definition(id, definition, %{}, catalog) do
      {:ok, document}
    end
  rescue
    error -> {:error, {:invalid_jido_agent, module, Exception.message(error)}}
  end

  defp next_revision(id, document, owner, module, catalog) do
    case Store.head(id) do
      {:error, :agent_not_found} -> {:ok, {id, 1, document}}
      {:ok, revision} -> compare(revision, document, owner, Atom.to_string(module), catalog)
      {:error, _reason} = error -> error
    end
  end

  defp compare(%{code_owner: existing} = revision, _document, owner, _module, _catalog)
       when existing != owner,
       do: conflict(revision, :different_code_owner)

  defp compare(%{code_owner: owner, code_module: module} = revision, document, owner, module, _) do
    previous = revision.document
    previous_definition = get_in(previous, ~w(definition definition))

    document =
      Enum.reduce(["name", "description"], document, fn field, next ->
        if previous[field] == (previous_definition[field] || ""),
          do: next,
          else: Map.put(next, field, previous[field])
      end)

    if document == revision.document,
      do: {:ok, nil},
      else: append_revision(revision, document)
  end

  defp compare(%{code_owner: owner} = revision, _document, owner, _module, _catalog),
    do: conflict(revision, :different_agent_module)

  defp compare(revision, document, _owner, _module, catalog) do
    with {:ok, previous} <- normalize(revision, catalog) do
      incoming = preserve_display(document, previous)
      {schedules, previous} = Map.pop(previous, "schedules")
      paths = Definition.change_paths(previous, incoming)
      paths = if schedules in [nil, []], do: paths, else: paths ++ [["schedules"]]

      if paths == [],
        do: append_revision(revision, incoming),
        else: conflict(revision, {:different_definition, paths})
    end
  end

  defp normalize(revision, catalog) do
    case Definition.validate(revision.document, catalog) do
      {:ok, normalized, _capabilities} -> {:ok, normalized}
      {:error, _reason} -> conflict(revision, :saved_definition_unavailable)
    end
  end

  defp preserve_display(document, previous),
    do: Map.merge(document, Map.take(previous, ["name", "description"]))

  defp append_revision(revision, document),
    do: {:ok, {revision.id, revision.stream_version + 1, document}}

  defp conflict(revision, reason) do
    {:error,
     {:agent_declaration_conflict, Map.get(revision, :code_owner, :studio),
      revision.stream_version, reason}}
  end
end
