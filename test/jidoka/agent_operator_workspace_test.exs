defmodule Jidoka.AgentOperatorWorkspaceTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Plugin.Context.Admission
  alias Jido.Signal
  alias Jidoka.Agents.Operator.Workspace
  alias Jidoka.Realm

  test "binds the private Operator Turn to the granted Realm operations" do
    expect(Realm, :default_binding, fn ->
      {:ok, [backend: {__MODULE__, self()}, grants: [:read]]}
    end)

    assert {:ok, {:ok, runtime}} = Workspace.admit(nil, admission(), [])
    context = %{plugin_inputs: %{Workspace => %{runtime: {:ok, runtime}}}}

    assert {:ok, %{operation: :read, path: "notes.txt", content: "Release notes"}} =
             Workspace.file(context, :read, "notes.txt")

    assert_received {:realm_read, "notes.txt"}
    assert {:error, :permission_denied} = Workspace.file(context, :delete, "notes.txt")
  end

  test "requires the private Operator scope and propagates an unavailable Realm" do
    admission = admission()
    expect(Realm, :default_binding, fn -> {:error, :realm_archived} end)

    assert {:ok, {:error, :operator_realm_required}} =
             Workspace.admit(nil, %{admission | caller_context: %{}}, [])

    assert {:ok, {:error, :operator_realm_required}} =
             Workspace.admit(nil, %{admission | agent_id: "another"}, [])

    assert {:ok, {:error, :realm_archived} = runtime} = Workspace.admit(nil, admission, [])

    assert {:error, :realm_archived} =
             Workspace.file(%{plugin_inputs: %{Workspace => %{runtime: runtime}}}, :read, "notes")

    assert {:error, :operator_realm_required} = Workspace.file(%{}, :read, "notes")
  end

  def run(pid, :read, path, nil) do
    send(pid, {:realm_read, path})
    {:ok, "Release notes"}
  end

  defp admission do
    %Admission{
      plugin: Workspace,
      agent_id: "operator",
      agent_module: Jidoka.Agents.Operator.Agent,
      signal: Signal.new!("jido.ai.request", %{}, source: "/test"),
      caller_context: %{jidoka_operator_dm_id: "room_private"},
      plugin_state: nil,
      prepared_input: [%{name: :default, profile: :files}],
      state_version: 0
    }
  end
end
