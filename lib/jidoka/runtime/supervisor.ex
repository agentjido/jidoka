defmodule Jidoka.Runtime.Supervisor do
  @moduledoc false

  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    Supervisor.init(
      [
        Jidoka.Jido,
        {Task.Supervisor, name: Jidoka.Runtime.Tasks},
        Jidoka.Runtime.Delivery
      ],
      strategy: :one_for_all
    )
  end
end
