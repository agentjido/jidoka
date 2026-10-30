defmodule Jidoka.WorkspacesTest do
  use ExUnit.Case, async: true

  alias Jidoka.Workspaces
  alias Jidoka.Workspaces.Handle

  test "opens an isolated Jido Workspace with host-selected storage" do
    id = "workspace-#{System.unique_integer([:positive])}"
    assert {:ok, %Handle{id: ^id} = workspace} = Workspaces.open(id)

    assert :ok = Workspaces.mkdir(workspace, "/src")
    assert :ok = Workspaces.write(workspace, "/src/input.txt", "hello")
    assert {:ok, "hello"} = Workspaces.read(workspace, "/src/input.txt")
    assert {:ok, [_entry]} = Workspaces.list(workspace, "/src")
    assert {:ok, %Jido.VFS.Capture{}, _revision} = Workspaces.capture(workspace)

    assert {:error, %Jido.Workspace.Error{code: :policy_denied}} =
             Workspaces.run(workspace, "pwd")

    assert :ok = Workspaces.close(workspace)
    assert :ok = Workspaces.close(workspace)
  end

  test "does not let a caller select a storage adapter" do
    assert {:error, :invalid_input} =
             Workspaces.open("invalid-options", adapter: Jido.VFS.Adapter.Local)
  end
end
