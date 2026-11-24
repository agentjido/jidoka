defmodule JidokaLinkTest.LocalFacadeTest do
  use Jidoka.StorageCase, async: false

  test "local operations return their existing Elixir values" do
    assert {:ok, []} = JidokaLink.agents(:list)

    assert %{local_servers: servers} =
             JidokaLink.inference({:scan, [mode: :local, refresh?: false]})

    assert Enum.any?(servers, &match?(%{id: :ollama, models: []}, &1))
    assert is_list(JidokaLink.inference(:providers))
    assert {:ok, %{snapshot: %{started_at: nil}}} = JidokaLink.onboarding(:guide)
    assert {:ok, %{started_at: %DateTime{}}} = JidokaLink.onboarding({:start, "Desk"})
    assert "/sign-in" = JidokaLink.authentication(:sign_in_path)
    assert nil == JidokaLink.authentication({:scope, nil})

    assert {:error, :local_device_required} =
             JidokaLink.authentication({:sign_in_local_owner, {192, 0, 2, 1}})

    assert %{status: :healthy, agent_count: 0} = JidokaLink.system_health()
  end

  test "the local catalog checks operation names and argument counts" do
    assert {:error, %{"code" => "unknown_operation"}} = JidokaLink.agents({:get, "one"})
    assert {:error, %{"code" => "invalid_input"}} = JidokaLink.inference(:scan)
  end
end
