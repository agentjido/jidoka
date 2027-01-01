defmodule Jidoka.Agents.Builder.Workspace do
  @moduledoc """
  Binds a Builder instance to the Realm saved in its state.

  Supply the Realm when you create the instance:

      Jidoka.create_agent_instance("builder", key,
        definition_version: version,
        state: %{workspace: %{realm_id: realm_id}}
      )

  Each Turn resolves the Realm again, so an archived Realm or a changed
  profile applies to the next Turn. The state can also hold rules that
  narrow what the instance may change. See `Jidoka.Agents.Builder.Rules`.
  """

  alias Jido.Joi
  alias Jido.Plugin.Context.Admission
  alias Jido.Realm.Plugin
  alias Jidoka.Agents.Builder.{Guests, Rules}
  alias Jidoka.Realm

  use Jido.Plugin,
    id: "jidoka/agents/builder/workspace",
    sections: Plugin.sections(),
    option_keys: [agent: [:realms]]

  @impl Jido.Agent.Extension
  defdelegate lower(dsl, config), to: Plugin

  @impl Jido.Agent.Extension
  defdelegate normalize(config), to: Plugin

  @impl Jido.Plugin
  defdelegate prepare(preparation, opts), to: Plugin

  @impl Jido.Plugin
  def state_spec(_opts) do
    realm_id = Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.optional()
    {:workspace, Joi.object(%{realm_id: realm_id, rules: Rules.schema()}) |> Joi.default(%{})}
  end

  @impl Jido.Plugin
  def admit(
        runtime,
        %Admission{
          agent_id: "instance:" <> _,
          plugin_state: %{realm_id: id} = state,
          prepared_input: [%{name: :default}]
        } = admission,
        _opts
      )
      when is_binary(id) do
    with {:ok, options} <- Realm.binding(id),
         {:ok, binding} <- Plugin.admit(runtime, admission, bindings: %{default: options}) do
      {:ok, {:bound, binding, Map.get(state, :rules, [])}}
    else
      {:error, reason} -> {:ok, {:error, reason}}
    end
  end

  def admit(_runtime, _admission, _opts), do: {:ok, {:error, :builder_realm_required}}

  @doc "Returns a context that selects the instance's Realm, with the instance's rules."
  @spec context(map()) :: {:ok, map(), [Rules.rule()]} | {:error, term()}
  def context(context) do
    # The Plugin input is a struct, so match it instead of using Access.
    case context do
      %{plugin_inputs: %{__MODULE__ => %{runtime: {:bound, binding, rules}}} = inputs} ->
        {:ok, %{context | plugin_inputs: Map.put(inputs, Plugin, %{runtime: binding})}, rules}

      %{plugin_inputs: %{__MODULE__ => %{runtime: {:error, _reason} = error}}} ->
        error

      _unbound ->
        {:error, :builder_realm_required}
    end
  end

  @doc """
  Returns a context in which the instance's Realm is a session that can run
  commands. The host must have configured a runner.
  """
  @spec guest_context(map()) :: {:ok, map(), [Rules.rule()]} | {:error, term()}
  def guest_context(context) do
    with {:ok, %{plugin_inputs: inputs} = context, rules} <- context(context),
         %{runtime: %{bindings: %{"default" => binding} = bindings} = runtime} <- inputs[Plugin],
         %{target: {Jido.Realm.Local, root}, grants: grants} <- binding,
         {:ok, session, profile} <- Guests.session(root) do
      grants = if is_list(grants), do: Enum.uniq([:run | grants]), else: grants
      binding = %{binding | target: {:session, session, profile}, grants: grants}
      runtime = %{runtime | bindings: %{bindings | "default" => binding}}
      {:ok, %{context | plugin_inputs: Map.put(inputs, Plugin, %{runtime: runtime})}, rules}
    else
      {:error, _reason} = error -> error
      _other -> {:error, :builder_realm_required}
    end
  end
end
