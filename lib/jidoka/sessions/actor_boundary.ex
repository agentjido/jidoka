defmodule Jidoka.Sessions.ActorBoundary do
  @moduledoc """
  Immutable Actor identity recorded when a durable Session starts.

  The stream version records the exact Actor head at creation time. The
  definition version identifies the Agent definition that owns the Session.
  Actor lifecycle events can increase the stream version without changing the
  Session definition boundary.
  """

  @enforce_keys [:actor_id, :stream_version, :definition_version]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          actor_id: String.t(),
          stream_version: pos_integer(),
          definition_version: pos_integer()
        }

  @doc "Builds a Session boundary from one public Actor view."
  @spec from_actor(map()) :: {:ok, t()} | {:error, :invalid_actor_boundary}
  def from_actor(%{
        id: actor_id,
        stored: %{stream_version: stream_version, definition_version: definition_version}
      })
      when is_binary(actor_id) and is_integer(stream_version) and stream_version > 0 and
             is_integer(definition_version) and definition_version > 0 do
    {:ok,
     %__MODULE__{
       actor_id: actor_id,
       stream_version: stream_version,
       definition_version: definition_version
     }}
  end

  def from_actor(_actor), do: {:error, :invalid_actor_boundary}

  @doc "Checks that an Actor still uses the Session's Agent definition."
  @spec matches_definition?(t(), map()) :: boolean()
  def matches_definition?(
        %__MODULE__{actor_id: actor_id, definition_version: definition_version},
        %{id: actor_id, stored: %{definition_version: definition_version}}
      ),
      do: true

  def matches_definition?(_boundary, _actor), do: false

  @doc false
  @spec from_session(map()) :: {:ok, t()} | {:error, :invalid_actor_boundary}
  def from_session(%{
        actor_id: actor_id,
        actor_stream_version: stream_version,
        actor_definition_version: definition_version
      }) do
    from_actor(%{
      id: actor_id,
      stored: %{stream_version: stream_version, definition_version: definition_version}
    })
  end

  def from_session(_session), do: {:error, :invalid_actor_boundary}
end
