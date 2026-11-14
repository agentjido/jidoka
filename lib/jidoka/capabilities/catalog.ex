defmodule Jidoka.Capabilities.Catalog do
  @moduledoc "The immutable typed registry behind the capability library."

  use GenServer

  alias Jido.Agent
  alias Jido.Catalog, as: JidoCatalog
  alias Jidoka.Capabilities.Actions
  alias Jidoka.Capabilities.Actions.{Add, Greet, Increment, Multiply, ResetCounter}
  alias Jidoka.Capabilities.Agents.{Counter, Greeter, React}
  alias Jidoka.Capabilities.Profiles.WebBrowsing
  alias Jidoka.Capabilities.{Manifest, Skill}

  @configured_entries Application.compile_env(:jidoka, __MODULE__, [])
                      |> Keyword.get(:entries, %{})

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
    {"plugins/scheduler", 1} => {:plugin, Jido.Plugin.Timer},
    {"jido.ai/agent", 1} => {:plugin, Jido.AI.Agent.Plugin},
    {"jido.ai/reasoning/react", 1} => {:flow, Jido.AI.Reasoning.ReAct},
    {"jidoka/schemas/counter-state", 1} => {:schema, Counter.definition().schema},
    {"jidoka/schemas/greeter-state", 1} => {:schema, Greeter.definition().schema},
    {"jidoka/schemas/react-agent-state", 1} => {:schema, React.definition().schema}
  }

  @type server :: GenServer.server()
  @type entry :: {atom(), term()} | Manifest.t()
  @type entries :: %{optional(JidoCatalog.key()) => entry()}

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    entries = Keyword.get(opts, :entries, default_entries())

    case Keyword.get(opts, :name, __MODULE__) do
      nil -> GenServer.start_link(__MODULE__, entries)
      name -> GenServer.start_link(__MODULE__, entries, name: name)
    end
  end

  @spec registry(server()) :: JidoCatalog.t()
  def registry(server \\ __MODULE__), do: GenServer.call(server, :registry)

  @spec references(server()) :: [map()]
  def references(server \\ __MODULE__), do: GenServer.call(server, :references)

  @doc "Lists all validated capability manifests."
  @spec manifests(server()) :: [Manifest.t()]
  def manifests(server \\ __MODULE__), do: GenServer.call(server, :manifests)

  @doc "Returns one exact typed capability manifest."
  @spec manifest(JidoCatalog.key(), server()) ::
          {:ok, Manifest.t()} | {:error, {:unknown_capability, term()}}
  def manifest(reference, server \\ __MODULE__) do
    case Map.fetch(GenServer.call(server, :manifests_by_reference), reference) do
      {:ok, manifest} -> {:ok, manifest}
      :error -> {:error, {:unknown_capability, reference}}
    end
  end

  @doc "Returns current readiness for one exact capability."
  @spec readiness(JidoCatalog.key(), server()) :: {:ok, map()} | {:error, term()}
  def readiness(reference, server \\ __MODULE__) do
    with {:ok, manifest} <- manifest(reference, server), do: {:ok, Manifest.readiness(manifest)}
  end

  @spec list(atom(), server()) :: [{JidoCatalog.key(), {atom(), term()}}]
  def list(kind, server \\ __MODULE__) when is_atom(kind),
    do: GenServer.call(server, {:list, kind})

  @spec entries(server()) :: [{JidoCatalog.key(), {atom(), term()}}]
  def entries(server \\ __MODULE__) do
    server
    |> GenServer.call(:entries)
    |> Enum.sort_by(fn {{id, vsn}, {kind, _target}} -> {id, vsn, kind} end)
  end

  @spec fetch(JidoCatalog.key(), server()) ::
          {:ok, {atom(), term()}}
          | {:error, {:unknown_capability, JidoCatalog.key()}}
  def fetch(reference, server \\ __MODULE__) do
    case Map.fetch(GenServer.call(server, :entries), reference) do
      {:ok, entry} -> {:ok, entry}
      :error -> {:error, {:unknown_capability, reference}}
    end
  end

  @spec resolve(String.t(), pos_integer(), atom(), server()) :: {:ok, term()} | {:error, term()}
  def resolve(id, vsn, kind, server \\ __MODULE__)
      when is_binary(id) and is_integer(vsn) and vsn > 0 and is_atom(kind) do
    case fetch({id, vsn}, server) do
      {:ok, {^kind, target}} -> {:ok, target}
      {:ok, {actual, _target}} -> {:error, {:capability_kind_mismatch, kind, actual}}
      {:error, _reason} = error -> error
    end
  end

  @spec default_entries() :: entries()
  def default_entries do
    entries =
      @base_entries
      |> Map.merge(browser_entries())
      |> Map.merge(skill_entries())
      |> Map.put({WebBrowsing.id(), WebBrowsing.vsn()}, {:profile, WebBrowsing})

    merge_configured_entries(entries, @configured_entries)
  end

  @impl true
  def init(entries) when is_map(entries) and not is_struct(entries) do
    with {:ok, normalized} <- normalize_entries(entries),
         :ok <- load_targets(normalized),
         :ok <- validate_targets(normalized),
         {:ok, manifests} <- build_manifests(entries, normalized),
         {:ok, registry} <- build_registry(normalized) do
      {:ok, %{entries: normalized, manifests: manifests, registry: registry}}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  def init(_entries), do: {:stop, :invalid_capability_entries}

  @impl true
  def handle_call(:registry, _from, state), do: {:reply, state.registry, state}

  def handle_call(:entries, _from, state), do: {:reply, state.entries, state}

  def handle_call(:manifests, _from, state) do
    manifests = state.manifests |> Map.values() |> Enum.sort_by(&{&1.id, &1.vsn, &1.kind})
    {:reply, manifests, state}
  end

  def handle_call(:manifests_by_reference, _from, state),
    do: {:reply, state.manifests, state}

  def handle_call({:list, kind}, _from, state) do
    entries =
      state.entries
      |> Enum.filter(fn {_reference, {entry_kind, _target}} -> entry_kind == kind end)
      |> Enum.sort_by(fn {{id, vsn}, _entry} -> {id, vsn} end)

    {:reply, entries, state}
  end

  def handle_call(:references, _from, state) do
    references =
      state.manifests
      |> Enum.map(fn {{id, vsn}, manifest} ->
        %{"id" => id, "vsn" => vsn, "kind" => Atom.to_string(manifest.kind)}
      end)
      |> Enum.sort_by(&{&1["id"], &1["vsn"], &1["kind"]})

    {:reply, references, state}
  end

  defp normalize_entries(entries) do
    Enum.reduce_while(entries, {:ok, %{}}, fn
      {reference, %Manifest{} = manifest}, {:ok, normalized} ->
        if reference == {manifest.id, manifest.vsn} do
          {:cont, {:ok, Map.put(normalized, reference, Manifest.entry(manifest))}}
        else
          {:halt, {:error, {:invalid_capability_manifest, reference, :reference_mismatch}}}
        end

      {reference, {kind, target}}, {:ok, normalized} ->
        {:cont, {:ok, Map.put(normalized, reference, {kind, target})}}

      {reference, _entry}, _acc ->
        {:halt, {:error, {:invalid_capability_target, reference, :invalid_capability_entry}}}
    end)
  end

  defp build_manifests(source, normalized) do
    Enum.reduce_while(normalized, {:ok, %{}}, fn {reference, entry}, {:ok, manifests} ->
      result =
        case Map.fetch!(source, reference) do
          %Manifest{} = manifest -> Manifest.validate(manifest)
          _entry -> Manifest.new(reference, entry)
        end

      case result do
        {:ok, manifest} -> {:cont, {:ok, Map.put(manifests, reference, manifest)}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp build_registry(entries) do
    JidoCatalog.from_targets(
      __MODULE__,
      :jidoka,
      Map.new(entries, fn {key, {_kind, target}} -> {key, target} end)
    )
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
         :ok <- required_callbacks(target, [:authoring_contract, :schema]),
         :ok <- Actions.validate_workbench_target(target) do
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
         :ok <- Jido.Joi.validate_static(target) do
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
      kind = if module in Jido.Browser.ActionRegistry.actions(), do: :action, else: :plugin
      entry = Enum.find(List.wrap(module.__jido_catalog_manifest__()), &(&1.target == module))
      {{entry.id, entry.vsn}, {kind, module}}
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

  defp merge_configured_entries(entries, configured)
       when is_map(configured) and not is_struct(configured) do
    Map.merge(entries, configured, fn reference, current, addition ->
      if current == addition do
        current
      else
        raise "configured capability conflicts with packaged reference #{inspect(reference)}"
      end
    end)
  end

  defp merge_configured_entries(_entries, configured) do
    raise "configured capability entries must be a map, got: #{inspect(configured)}"
  end
end
