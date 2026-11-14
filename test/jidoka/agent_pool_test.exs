defmodule Jidoka.AgentPoolTest do
  use ExUnit.Case, async: false

  test "the application owns one Agent supervisor and one unique capability Catalog" do
    assert is_pid(Process.whereis(Jidoka.Capabilities.Catalog))
    assert is_pid(Process.whereis(Jidoka.Jido))
    assert is_pid(Process.whereis(Jido.Instance.Names.agent_supervisor(Jidoka.Jido)))
    assert is_pid(Process.whereis(Jido.Instance.Names.registry(Jidoka.Jido)))

    assert Registry.count(Jido.Instance.Names.registry(Jidoka.Jido)) >= 0
  end

  test "the application does not start a separate orchestration runtime" do
    configured_child_ids =
      Jidoka.Application.children()
      |> Enum.map(&Supervisor.child_spec(&1, []).id)

    live_child_ids =
      Jidoka.Supervisor
      |> Supervisor.which_children()
      |> Enum.map(&elem(&1, 0))

    assert Jidoka.Jido in configured_child_ids
    assert Jidoka.Capabilities.Catalog in configured_child_ids
    assert Jidoka.Startup in configured_child_ids
    assert Jidoka.Jido in live_child_ids
    assert Jidoka.Capabilities.Catalog in live_child_ids
    refute Jidoka.Runtime in configured_child_ids
  end
end
