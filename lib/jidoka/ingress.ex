defmodule Jidoka.Ingress do
  use Boundary,
    deps: [Jidoka.{Agents, Repo, Storage}],
    exports: [DeliveryCoordinator]

  @moduledoc """
  Owns one durable Signal buffer for each Agent.

  Inbox identity is deterministic. The Agent ID is also the Inbox ID.
  Items contain complete `Jido.Signal` envelopes and remain durable while the
  live Agent process is stopped.
  """

  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Ingress.{DeliveryCoordinator, Store}

  @type item_state :: :available | :claimed | :completed | :dead_letter | :discarded

  @doc "Stores one complete Signal in an Agent Inbox."
  @spec put(String.t(), Signal.t() | map(), keyword()) ::
          {:ok, {:created | :duplicate, map()}} | {:error, term()}
  def put(agent_id, signal, opts \\ [])

  def put(agent_id, signal, opts)
      when is_binary(agent_id) and is_list(opts) do
    with :ok <- keyword_options(opts),
         {:ok, signal} <- signal(signal) do
      agent_id
      |> for_agent(fn -> Store.put(agent_id, Signal.Codec.to_map(signal)) end)
      |> notify_delivery()
    end
  end

  def put(_agent_id, _signal, _opts), do: {:error, :invalid_inbox_signal}

  @doc "Returns one Agent Inbox."
  @spec get(String.t()) :: {:ok, map()} | {:error, term()}
  def get(agent_id) when is_binary(agent_id) do
    for_agent(agent_id, fn ->
      with {:ok, _inbox} <- Store.ensure_inbox(agent_id),
           do: Store.get_inbox(agent_id)
    end)
  end

  def get(_agent_id), do: {:error, :inbox_not_found}

  @doc "Lists recent items for one Agent Inbox."
  @spec list(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  def list(agent_id, opts \\ [])

  def list(agent_id, opts) when is_binary(agent_id) and is_list(opts) do
    with :ok <- agent_exists(agent_id),
         do: Store.list_items(agent_id, opts)
  end

  def list(_agent_id, _opts), do: {:error, :inbox_not_found}

  @doc "Claims the next available item for one Agent Inbox."
  @spec claim(String.t()) :: {:ok, map() | :busy | :empty} | {:error, term()}
  def claim(agent_id) when is_binary(agent_id) do
    with :ok <- agent_exists(agent_id), do: Store.claim_next(agent_id)
  end

  def claim(_agent_id), do: {:error, :inbox_not_found}

  @doc "Returns one Inbox item with its complete Signal envelope."
  @spec get_item(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate get_item(item_id), to: Store

  @doc "Pauses consumption for one Agent Inbox."
  @spec pause(String.t()) :: {:ok, map()} | {:error, term()}
  def pause(agent_id) when is_binary(agent_id) do
    for_agent(agent_id, fn ->
      Store.set_status(agent_id, :paused)
    end)
  end

  def pause(_agent_id), do: {:error, :inbox_not_found}

  @doc "Resumes consumption for one Agent Inbox."
  @spec resume(String.t()) :: {:ok, map()} | {:error, term()}
  def resume(agent_id) when is_binary(agent_id) do
    for_agent(agent_id, fn ->
      Store.set_status(agent_id, :active)
    end)
    |> notify_delivery()
  end

  def resume(_agent_id), do: {:error, :inbox_not_found}

  @doc "Retries one terminal Inbox item."
  @spec retry(String.t()) :: {:ok, map()} | {:error, term()}
  def retry(item_id) when is_binary(item_id) do
    Store.retry(item_id)
    |> notify_delivery()
  end

  def retry(_item_id), do: {:error, :inbox_item_not_found}

  @doc "Discards one Inbox item that is not being processed."
  @spec discard(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate discard(item_id), to: Store

  @doc "Rotates the external bearer token for one Agent Inbox."
  @spec rotate_token(String.t()) ::
          {:ok, %{token: String.t(), token_prefix: String.t()}} | {:error, term()}
  def rotate_token(agent_id) when is_binary(agent_id) do
    for_agent(agent_id, fn ->
      Store.rotate_token(agent_id)
    end)
  end

  def rotate_token(_agent_id), do: {:error, :inbox_not_found}

  @doc false
  defdelegate authenticate(agent_id, token), to: Store

  @doc false
  defdelegate destroy(agent_id), to: Store

  @doc false
  @spec prepare_agent_deletion(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate prepare_agent_deletion(agent_id), to: Store, as: :prepare_deletion

  @doc false
  @spec delete_agent_records(String.t()) :: :ok | {:error, term()}
  defdelegate delete_agent_records(agent_id), to: Store, as: :destroy

  @doc false
  defdelegate lifecycle(item_id), to: Store, as: :list_lifecycle

  defp agent_exists(agent_id) do
    case Agents.agent_status(agent_id) do
      :not_found -> {:error, :agent_not_found}
      :deleting -> {:error, :agent_deleting}
      :deleted -> {:error, :agent_deleted}
      {:error, reason} -> {:error, reason}
      _status -> :ok
    end
  end

  defp for_agent(agent_id, operation) do
    with :ok <- agent_exists(agent_id),
         {:ok, result} <- operation.() do
      case agent_exists(agent_id) do
        :ok ->
          {:ok, result}

        {:error, :agent_not_found} = error ->
          case Store.destroy(agent_id) do
            :ok -> error
            {:error, _reason} -> {:error, :inbox_storage_error}
          end

        {:error, _reason} = error ->
          error
      end
    end
  end

  defp signal(%Signal{} = signal), do: {:ok, signal}
  defp signal(signal) when is_map(signal), do: Signal.Codec.from_map(signal)
  defp signal(_signal), do: {:error, :invalid_inbox_signal}

  defp keyword_options(opts) do
    if Keyword.keyword?(opts) and opts == [], do: :ok, else: {:error, :invalid_inbox_options}
  end

  defp notify_delivery({:ok, _value} = result) do
    DeliveryCoordinator.wake()
    result
  end

  defp notify_delivery(result), do: result
end
