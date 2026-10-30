defmodule Jidoka.Capabilities.Catalog do
  @moduledoc "The add-only typed registry behind the capability library."

  use GenServer

  alias Jido.Agent
  alias Jido.Authoring.Registry, as: AuthoringRegistry
  alias Jidoka.Capabilities.Actions.{Add, Greet, Increment, Multiply, ResetCounter}
  alias Jidoka.Capabilities.Agents.{Counter, Greeter, React}
  alias Jidoka.Capabilities.Profiles.WebBrowsing
  alias Jidoka.Capabilities.Skill

  @base_entries %{
    {"jidoka/agents/counter", 1} => {:agent, Counter},
    {"jidoka/agents/greeter", 1} => {:agent, Greeter},
    {"jidoka/agents/react", 1} => {:agent, React},
    {"actions/greet/v1", 1} => {:action, Greet},
    {"actions/increment/v1", 1} => {:action, Increment},
    {"actions/add/v1", 1} => {:action, Add},
    {"actions/multiply/v1", 1} => {:action, Multiply},
    {"actions/reset-counter/v1", 1} => {:action, ResetCounter},
    {"jidoka/keys/amount", 1} => {:atom, :amount},
    {"jidoka/keys/data", 1} => {:atom, :data},
    {"jidoka/keys/scheduler", 1} => {:atom, :scheduler},
    {"plugins/scheduler", 1} => {:plugin, Jido.Plugin.Scheduler},
    {"jido.ai/agent", 1} => {:plugin, Jido.AI.Agent.Plugin},
    {"jido.ai/reasoning/react", 1} => {:flow, Jido.AI.Reasoning.ReAct},
    {"jidoka/schemas/counter-state", 1} => {:schema, Counter.definition().schema},
    {"jidoka/schemas/greeter-state", 1} => {:schema, Greeter.definition().schema},
    {"jidoka/schemas/react-agent-state", 1} => {:schema, React.definition().schema}
  }

  @type server :: GenServer.server()
  @type entries :: %{optional(AuthoringRegistry.key()) => AuthoringRegistry.entry()}

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    entries = Keyword.get(opts, :entries, default_entries())

    case Keyword.get(opts, :name, __MODULE__) do
      nil -> GenServer.start_link(__MODULE__, entries)
      name -> GenServer.start_link(__MODULE__, entries, name: name)
    end
  end

  @spec registry(server()) :: AuthoringRegistry.t()
  def registry(server \\ __MODULE__), do: GenServer.call(server, :registry)

  @spec revision(server()) :: non_neg_integer()
  def revision(server \\ __MODULE__), do: GenServer.call(server, :revision)

  @spec references(server()) :: [map()]
  def references(server \\ __MODULE__), do: GenServer.call(server, :references)

  @spec list(atom(), server()) :: [{AuthoringRegistry.key(), AuthoringRegistry.entry()}]
  def list(kind, server \\ __MODULE__) when is_atom(kind),
    do: GenServer.call(server, {:list, kind})

  @spec entries(server()) :: [{AuthoringRegistry.key(), AuthoringRegistry.entry()}]
  def entries(server \\ __MODULE__) do
    server
    |> registry()
    |> Map.fetch!(:entries)
    |> Enum.sort_by(fn {{id, vsn}, {kind, _target}} -> {id, vsn, kind} end)
  end

  @spec fetch(AuthoringRegistry.key(), server()) ::
          {:ok, AuthoringRegistry.entry()}
          | {:error, {:unknown_capability, AuthoringRegistry.key()}}
  def fetch(reference, server \\ __MODULE__) do
    case Map.fetch(registry(server).entries, reference) do
      {:ok, entry} -> {:ok, entry}
      :error -> {:error, {:unknown_capability, reference}}
    end
  end

  @spec resolve(String.t(), pos_integer(), atom(), server()) :: {:ok, term()} | {:error, term()}
  def resolve(id, vsn, kind, server \\ __MODULE__)
      when is_binary(id) and is_integer(vsn) and vsn > 0 and is_atom(kind) do
    server
    |> registry()
    |> AuthoringRegistry.resolve({id, vsn}, kind)
  end

  @spec register(entries(), server()) :: :ok | {:error, term()}
  def register(entries, server \\ __MODULE__)

  def register(entries, server) when is_map(entries) and not is_struct(entries),
    do: GenServer.call(server, {:register, entries})

  def register(_entries, _server), do: {:error, :invalid_capability_entries}

  @spec default_entries() :: entries()
  def default_entries do
    @base_entries
    |> Map.merge(browser_entries())
    |> Map.merge(skill_entries())
    |> Map.put({WebBrowsing.id(), WebBrowsing.vsn()}, {:profile, WebBrowsing})
  end

  @impl true
  def init(entries) do
    case build_registry(entries) do
      {:ok, registry} -> {:ok, %{entries: entries, registry: registry, revision: 0}}
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_call(:registry, _from, state), do: {:reply, state.registry, state}
  def handle_call(:revision, _from, state), do: {:reply, state.revision, state}

  def handle_call({:list, kind}, _from, state) do
    entries =
      state.entries
      |> Enum.filter(fn {_reference, {entry_kind, _target}} -> entry_kind == kind end)
      |> Enum.sort_by(fn {{id, vsn}, _entry} -> {id, vsn} end)

    {:reply, entries, state}
  end

  def handle_call(:references, _from, state) do
    references =
      state.entries
      |> Enum.map(fn {{id, vsn}, {kind, _target}} ->
        %{"id" => id, "vsn" => vsn, "kind" => Atom.to_string(kind)}
      end)
      |> Enum.sort_by(&{&1["id"], &1["vsn"], &1["kind"]})

    {:reply, references, state}
  end

  def handle_call({:register, additions}, _from, state) do
    with :ok <- additive(state.entries, additions),
         entries = Map.merge(state.entries, additions),
         {:ok, registry} <- build_registry(entries) do
      if entries == state.entries do
        {:reply, :ok, state}
      else
        {:reply, :ok,
         %{state | entries: entries, registry: registry, revision: state.revision + 1}}
      end
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  defp additive(current, additions) do
    Enum.reduce_while(additions, :ok, fn {reference, entry}, :ok ->
      case Map.fetch(current, reference) do
        :error -> {:cont, :ok}
        {:ok, ^entry} -> {:cont, :ok}
        {:ok, _other} -> {:halt, {:error, {:capability_entry_conflict, reference}}}
      end
    end)
  end

  defp build_registry(entries) do
    with :ok <- load_targets(entries),
         :ok <- validate_targets(entries),
         do: AuthoringRegistry.new(entries)
  end

  defp load_targets(entries) do
    Enum.reduce_while(entries, :ok, fn
      {reference, {kind, target}}, :ok
      when kind in [:action, :agent, :flow, :plugin, :profile] and is_atom(target) ->
        case Code.ensure_loaded(target) do
          {:module, ^target} ->
            {:cont, :ok}

          {:error, reason} ->
            {:halt, {:error, {:capability_target_unavailable, reference, reason}}}
        end

      {_entry, _target}, :ok ->
        {:cont, :ok}
    end)
  end

  defp validate_targets(entries) do
    Enum.reduce_while(entries, :ok, fn
      {reference, {kind, target}}, :ok ->
        case validate_target(kind, target) do
          :ok -> {:cont, :ok}
          {:error, reason} -> {:halt, {:error, {:invalid_capability_target, reference, reason}}}
        end

      {reference, _entry}, :ok ->
        {:halt, {:error, {:invalid_capability_target, reference, :invalid_capability_entry}}}
    end)
  end

  defp validate_target(:action, target) do
    with :ok <- Jido.Instruction.validate(target),
         :ok <- required_callbacks(target, [:authoring_contract, :schema]) do
      :ok
    end
  end

  defp validate_target(:flow, target) do
    with :ok <- Jido.Instruction.validate(target),
         do: required_callbacks(target, [:authoring_contract])
  end

  defp validate_target(:agent, target) do
    with :ok <- required_callbacks(target, [:definition]),
         %Agent{} = definition <- target.definition(),
         true <- Agent.definition?(definition),
         {:ok, %Agent{}} <- Agent.validate(definition) do
      :ok
    else
      false -> {:error, :expected_agent_definition}
      other -> {:error, {:invalid_agent_definition, other}}
    end
  rescue
    error -> {:error, {:agent_definition_exception, Exception.message(error)}}
  catch
    kind, reason -> {:error, {:agent_definition_failure, kind, reason}}
  end

  defp validate_target(:plugin, target) do
    case Jido.Plugin.Normalizer.normalize_all([target]) do
      {:ok, [_spec]} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_target(:profile, target) do
    required_callbacks(target, [:id, :vsn, :name, :description, :capabilities])
  end

  defp validate_target(:skill, %Skill{name: name, description: description}) do
    case Jido.AI.Skill.load([Skill.root()], name) do
      {:ok, %{description: ^description}} -> :ok
      {:ok, _skill} -> {:error, :skill_metadata_mismatch}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_target(:skill, _target), do: {:error, :expected_skill}

  defp validate_target(:schema, target) do
    with true <- not is_nil(Zoi.Type.impl_for(target)),
         :ok <- Jido.Authoring.validate_static(target) do
      :ok
    else
      false -> {:error, :expected_zoi_schema}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_target(:atom, target)
       when is_atom(target) and target not in [nil, true, false],
       do: :ok

  defp validate_target(:atom, _target), do: {:error, :expected_atom}
  defp validate_target(kind, _target), do: {:error, {:unsupported_capability_kind, kind}}

  defp required_callbacks(module, callbacks) do
    case Enum.find(callbacks, &(not function_exported?(module, &1, 0))) do
      nil -> :ok
      callback -> {:error, {:missing_callback, callback, 0}}
    end
  end

  defp browser_entries do
    modules =
      Jido.Browser.ActionRegistry.actions() ++
        [Jido.Browser.Plugin, Jido.Browser.Plugin.Debug, Jido.Browser.Plugin.All]

    Map.new(modules, fn module ->
      %{id: id, kind: kind, target: target, vsn: vsn} = module.__jido_authoring__()
      {{id, vsn}, {kind, target}}
    end)
  end

  defp skill_entries do
    case Skill.discover() do
      {:ok, skills} ->
        Map.new(skills, fn skill ->
          {{"skills/#{skill.name}", 1}, {:skill, skill}}
        end)

      {:error, reason} ->
        raise "cannot load packaged Jido AI Skills: #{inspect(reason)}"
    end
  end
end
