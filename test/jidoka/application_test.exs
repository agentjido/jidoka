defmodule Jidoka.ApplicationTest do
  use ExUnit.Case, async: true

  test "the endpoint follows the synchronous startup gate" do
    children = Jidoka.Supervisor.children()
    startup_index = Enum.find_index(children, &match?({Jidoka.Startup, _opts}, &1))

    assert is_integer(startup_index)
    refute JidokaWeb.Endpoint in children

    assert [{Jidoka.Supervisor, _opts}, JidokaWeb.Endpoint] =
             Enum.take(Jidoka.Application.children(), -2)

    refute Enum.any?(children, &match?({Task, _operation}, &1))

    assert Jidoka.Storage.repo() in children
    refute Jidoka.Jido in children
    refute Process.whereis(Jidoka.Jido)
    assert is_pid(Process.whereis(JidokaWeb.Endpoint))
  end

  test "forwards runtime configuration changes to the endpoint" do
    assert :ok = Jidoka.Application.config_change(%{}, %{}, [])
  end
end
