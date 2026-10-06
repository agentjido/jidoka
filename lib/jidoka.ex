defmodule Jidoka do
  @moduledoc """
  The public API for the Jidoka Actor server.
  """

  @doc "Creates one data-defined Actor in the Jidoka topology."
  @spec create_actor(map()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def create_actor(attrs), do: Jidoka.Actors.create(attrs)

  @doc "Validates and saves one Actor definition without starting it."
  @spec save_actor(map()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def save_actor(attrs), do: Jidoka.Actors.save(attrs)

  @doc "Turns one saved Actor definition into a runtime member."
  @spec start_actor(String.t()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def start_actor(identity), do: Jidoka.Actors.start(identity)

  @doc "Lists the Actor definitions in the Jidoka topology."
  @spec list_actors() :: {:ok, [Jidoka.Actors.actor_view()]} | {:error, term()}
  def list_actors, do: Jidoka.Actors.list()

  @doc "Returns one Actor view from the root topology."
  @spec get_actor(String.t()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def get_actor(identity), do: Jidoka.Actors.get(identity)

  @doc "Returns the Actions that product Actor definitions can select."
  @spec actions() :: [map()]
  def actions, do: Jidoka.Library.entries()

  @doc "Returns the root topology runtime status."
  @spec status() :: map() | {:error, term()}
  def status, do: Jidoka.Actors.status()

  @doc "Sends one Signal to a topology member."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          Jido.AgentServer.signal_result() | {:error, term()}
  def call(identity, signal_type, input, opts \\ []),
    do: Jidoka.Actors.call(identity, signal_type, input, opts)

  @doc "Rebuilds the current Actor projection from the accepted event stream."
  @spec rebuild_actor_projection() ::
          {:ok, %{actors: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild_actor_projection, do: Jidoka.Actors.rebuild_projection()
end
