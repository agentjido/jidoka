defmodule JidokaTest.BuilderRunner do
  @moduledoc false
  # Stands in for a container runner. It runs nothing.

  @behaviour Jido.Realm.Runner

  alias Jido.Realm.Runner

  @impl true
  def prepare(:bash, _lease, config), do: {:ok, config}

  @impl true
  def controls(_config), do: [:bash_command, :checked_source]

  @impl true
  def execute(%{test: test, result: {status, exit_code, output}}, request, _grants) do
    send(test, {:guest_run, request})
    {:ok, Runner.result(status, exit_code, output)}
  end
end
