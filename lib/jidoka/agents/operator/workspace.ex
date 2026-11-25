defmodule Jidoka.Agents.Operator.Workspace do
  @moduledoc "Binds The Operator's default Realm for trusted Actions."

  alias Jido.Plugin.Context.Admission
  alias Jido.Realm.Plugin
  alias Jidoka.Realm

  use Jido.Plugin,
    id: "jidoka/agents/operator/workspace",
    sections: Plugin.sections(),
    option_keys: [agent: [:realms]]

  @impl Jido.Agent.Extension
  defdelegate lower(dsl, config), to: Plugin

  @impl Jido.Agent.Extension
  defdelegate normalize(config), to: Plugin

  @impl Jido.Plugin
  defdelegate prepare(preparation, opts), to: Plugin

  @impl Jido.Plugin
  def admit(
        runtime,
        %Admission{
          agent_id: "operator",
          caller_context: %{jidoka_operator_dm_id: room},
          prepared_input: [%{name: :default}]
        } = admission,
        _opts
      )
      when is_binary(room) do
    binding =
      with {:ok, options} <- Realm.default_binding() do
        Plugin.admit(runtime, admission, bindings: %{default: options})
      end

    {:ok, binding}
  end

  def admit(_runtime, _admission, _opts), do: {:ok, {:error, :operator_realm_required}}

  @doc "Uses the default Realm file binding for the current Turn."
  def file(context, operation, path, input \\ nil) do
    case get_in(context, [:plugin_inputs, __MODULE__, :runtime]) do
      {:ok, binding} ->
        context = put_in(context.plugin_inputs[Plugin], %{runtime: binding})
        Jido.Realm.file(context, :default, operation, path, input)

      {:error, _reason} = error ->
        error

      nil ->
        {:error, :operator_realm_required}
    end
  end
end
