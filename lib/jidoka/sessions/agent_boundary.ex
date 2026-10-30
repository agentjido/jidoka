defmodule Jidoka.Sessions.AgentBoundary do
  @moduledoc """
  Immutable Agent identity recorded when a durable Session starts.

  The stream version records the exact Agent head at creation time. The
  definition version identifies the Agent definition that owns the Session.
  Agent lifecycle events can increase the stream version without changing the
  Session definition boundary.
  """

  @enforce_keys [:agent_id, :stream_version, :definition_version]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          agent_id: String.t(),
          stream_version: pos_integer(),
          definition_version: pos_integer()
        }

  @doc "Builds a Session boundary from one public Agent view."
  @spec from_agent(map()) :: {:ok, t()} | {:error, :invalid_agent_boundary}
  def from_agent(%{
        id: agent_id,
        stored: %{stream_version: stream_version, definition_version: definition_version}
      })
      when is_binary(agent_id) and is_integer(stream_version) and stream_version > 0 and
             is_integer(definition_version) and definition_version > 0 do
    {:ok,
     %__MODULE__{
       agent_id: agent_id,
       stream_version: stream_version,
       definition_version: definition_version
     }}
  end

  def from_agent(_agent), do: {:error, :invalid_agent_boundary}

  @doc "Checks that an Agent still uses the Session's Agent definition."
  @spec matches_definition?(t(), map()) :: boolean()
  def matches_definition?(
        %__MODULE__{agent_id: agent_id, definition_version: definition_version},
        %{id: agent_id, stored: %{definition_version: definition_version}}
      ),
      do: true

  def matches_definition?(_boundary, _agent), do: false

  @doc false
  @spec from_session(map()) :: {:ok, t()} | {:error, :invalid_agent_boundary}
  def from_session(%{
        agent_id: agent_id,
        agent_stream_version: stream_version,
        agent_definition_version: definition_version
      }) do
    from_agent(%{
      id: agent_id,
      stored: %{stream_version: stream_version, definition_version: definition_version}
    })
  end

  def from_session(_session), do: {:error, :invalid_agent_boundary}
end
