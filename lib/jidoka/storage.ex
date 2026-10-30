defmodule Jidoka.Storage do
  @moduledoc """
  Coordinates Jidoka durable storage without hiding each data shape.

  SQL records, Jido checkpoints, object bytes, and virtual files keep separate
  contracts. `Jidoka.Storage.Profile` selects their providers for the compiled
  product target.
  """

  alias Jidoka.Storage.Profile

  @spec profile() :: Profile.t()
  def profile, do: Profile.current()
end
