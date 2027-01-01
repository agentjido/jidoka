defmodule Pickle.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    Supervisor.start_link([Pickle.Repo, Jidoka.Supervisor], strategy: :one_for_one)
  end
end
