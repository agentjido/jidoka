defmodule Jidoka.Runtime do
  use Boundary,
    deps: [Jidoka.{Agents, Jido, Repo, Storage}],
    exports: [Supervisor, Sessions.Session]

  @moduledoc "Owns managed Agent instances, durable Inbox delivery, and private AI Sessions."

  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Runtime.{Delivery, Instance, Sessions, Store}
  alias Jidoka.Runtime.Ingress.Credentials

  @doc "Activates the instance pinned to an exact saved definition revision."
  def activate_agent(agent_id, opts \\ []) do
    with {:ok, version} <- revision_option(opts, :definition_version),
         {:ok, _} <- Agents.get(agent_id) do
      Delivery.run(agent_id, fn -> Instance.activate(agent_id, version) end)
    end
  end

  @doc "Reads the applied definition version and residency without activating an Agent."
  defdelegate get_agent_instance(agent_id), to: Instance, as: :get

  @doc "Stops the live activation and keeps its checkpoint."
  def hibernate_agent(agent_id) do
    with {:ok, _} <- Agents.get(agent_id) do
      Delivery.run(agent_id, fn -> Instance.hibernate(agent_id) end)
    end
  end

  @doc "Applies a saved definition to an idle instance and preserves compatible state."
  def apply_agent_revision(agent_id, version, opts) when is_integer(version) and version > 0 do
    with {:ok, expected} when is_integer(expected) <-
           revision_option(opts, :expected_definition_version),
         {:ok, _} <- Agents.get(agent_id) do
      Delivery.run(agent_id, fn -> Instance.apply_revision(agent_id, expected, version) end)
    else
      {:ok, nil} -> {:error, :invalid_agent_definition_version}
      {:error, _} = error -> error
    end
  end

  def apply_agent_revision(_agent_id, _version, _opts),
    do: {:error, :invalid_agent_definition_version}

  @doc "Stores a Signal and returns its durable Inbox receipt."
  def put_inbox_signal(agent_id, input, opts \\ [])

  def put_inbox_signal(agent_id, input, []) do
    with {:ok, signal} <- signal(input),
         {:ok, envelope} <- signal_envelope(signal),
         false <- String.starts_with?(envelope["source"], "/jidoka/runtime/sessions/"),
         {:ok, receipt} <- Store.put_signal(agent_id, envelope) do
      Delivery.wake()
      {:ok, receipt}
    else
      true -> {:error, :invalid_inbox_signal}
      {:error, _} = error -> error
    end
  end

  def put_inbox_signal(_agent_id, _input, _opts), do: {:error, :invalid_inbox_options}

  defdelegate get_inbox(agent_id), to: Store
  defdelegate get_inbox_item(item_id), to: Store, as: :get_item
  defdelegate list_inbox_items(agent_id, opts \\ []), to: Store, as: :list_items
  defdelegate authenticate_inbox(agent_id, token), to: Credentials, as: :authenticate

  def rotate_inbox_token(agent_id) do
    with {:ok, _} <- Agents.get(agent_id), do: Credentials.rotate_token(agent_id)
  end

  def pause_inbox(agent_id), do: Store.set_status(agent_id, :paused)

  def resume_inbox(agent_id) do
    with {:ok, inbox} <- Store.set_status(agent_id, :active) do
      Delivery.wake()
      {:ok, inbox}
    end
  end

  def retry_inbox_item(item_id) do
    with {:ok, item} <- Store.control(item_id, :retry) do
      Delivery.wake()
      {:ok, item}
    end
  end

  def discard_inbox_item(item_id), do: Store.control(item_id, :discard)

  @doc "Creates one saved conversation for the applied Agent revision."
  defdelegate create_session(agent_id, attrs \\ %{}), to: Store

  defdelegate get_session(session_id), to: Sessions, as: :get
  defdelegate list_sessions(agent_id, opts \\ []), to: Sessions, as: :list
  defdelegate list_session_summaries(agent_id, opts \\ []), to: Sessions, as: :list_summaries
  defdelegate close_session(session_id), to: Store

  @doc "Accepts one Session message and returns its durable Inbox receipt."
  def send_message(session_id, input, opts \\ [])

  def send_message(session_id, input, idempotency_key: key)
      when is_binary(input) and is_binary(key) and byte_size(key) in 1..255 do
    with true <- String.valid?(input) and String.valid?(key),
         text when text != "" <- String.trim(input),
         {:ok, receipt} <- Store.put_message(session_id, text, key) do
      Delivery.wake()
      {:ok, receipt}
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_session_message}
    end
  end

  def send_message(_session_id, _input, _opts), do: {:error, :invalid_session_message}

  defp revision_option([], _key), do: {:ok, nil}

  defp revision_option([{key, version}], key) when is_integer(version) and version > 0,
    do: {:ok, version}

  defp revision_option(_opts, _key), do: {:error, :invalid_agent_definition_version}

  defp signal(%Signal{} = signal), do: {:ok, signal}

  defp signal(input) when is_map(input) do
    case Signal.Codec.from_map(input) do
      {:ok, signal} -> {:ok, signal}
      {:error, _} -> {:error, :invalid_inbox_signal}
    end
  end

  defp signal(_input), do: {:error, :invalid_inbox_signal}

  defp signal_envelope(signal) do
    with {:ok, encoded} <- Signal.Codec.serialize(signal),
         {:ok, envelope} <- JSON.decode(encoded) do
      {:ok, envelope}
    else
      {:error, _} -> {:error, :invalid_inbox_signal}
    end
  end
end
