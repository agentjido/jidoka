defmodule JidokaLink.Subscriptions do
  @moduledoc false

  use GenServer

  alias JidokaLink.Middleware
  alias JidokaLink.Signals.{ChatChanged, ChatTurnChanged, WorkChanged}

  @max_subscriptions 64

  def start_link(principal), do: GenServer.start_link(__MODULE__, {self(), principal})

  def subscribe(context, topic), do: call(context, :subscribe, topic)
  def unsubscribe(context, id), do: call(context, :unsubscribe, id)
  def close(context), do: call(context, :close, nil)

  defp call(%{event_stream: stream, principal: principal}, command, value) do
    GenServer.call(stream, {command, principal, value})
  catch
    :exit, _reason -> {:error, :forbidden}
  end

  @impl true
  def init({owner, principal}) do
    {:ok, %{owner: owner, monitor: Process.monitor(owner), principal: principal, topics: %{}}}
  end

  @impl true
  def handle_call(
        {:subscribe, principal, topic},
        {owner, _tag},
        %{owner: owner, principal: principal} = state
      ) do
    case Map.fetch(state.topics, topic) do
      {:ok, id} ->
        case access(principal, topic) do
          {:ok, _result} ->
            {:reply, {:ok, id}, state}

          {:error, reason} when reason in [:room_not_found, :turn_not_found] ->
            {:reply, {:error, :forbidden}, remove(state, topic)}

          {:error, _reason} ->
            {:reply, {:error, :forbidden}, state}
        end

      :error when map_size(state.topics) >= @max_subscriptions ->
        {:reply, {:error, %{"code" => "subscription_limit"}}, state}

      :error ->
        case listen(principal, topic) do
          :ok ->
            id = Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
            {:reply, {:ok, id}, put_in(state.topics[topic], id)}

          {:error, _reason} ->
            {:reply, {:error, :forbidden}, state}
        end
    end
  end

  def handle_call(
        {:unsubscribe, principal, id},
        {owner, _tag},
        %{owner: owner, principal: principal} = state
      ) do
    case Enum.find(state.topics, fn {_topic, subscription_id} -> subscription_id == id end) do
      {topic, ^id} -> {:reply, :ok, remove(state, topic)}
      nil -> {:reply, :ok, state}
    end
  end

  def handle_call(
        {:close, principal, nil},
        {owner, _tag},
        %{owner: owner, principal: principal} = state
      ),
      do: {:stop, :normal, :ok, state}

  def handle_call(_request, _caller, state), do: {:reply, {:error, :forbidden}, state}

  @impl true
  def handle_info({:chat_changed, room}, state), do: deliver(state, {:room, room})

  def handle_info({:chat_turn_changed, room, agent, turn}, state),
    do: deliver(state, {:turn, room, agent, turn})

  def handle_info({:jidoka, :agent_work_changed, agent, id}, state) do
    with {:ok, subscription} <- Map.fetch(state.topics, {:work, agent}) do
      event =
        WorkChanged.new!(%{"agent_id" => agent, "id" => id, "subscription_id" => subscription})

      send(state.owner, {:jidoka_link_event, self(), Middleware.run(:outbound, event)})
    end

    {:noreply, state}
  end

  def handle_info({:DOWN, ref, :process, _owner, _reason}, %{monitor: ref} = state) do
    {:stop, :normal, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp deliver(state, topic) do
    case Map.fetch(state.topics, topic) do
      {:ok, id} ->
        case access(state.principal, topic) do
          {:ok, _result} ->
            signal = Middleware.run(:outbound, event(topic, id))
            send(state.owner, {:jidoka_link_event, self(), signal})
            {:noreply, state}

          {:error, reason} when reason in [:room_not_found, :turn_not_found] ->
            {:noreply, remove(state, topic)}

          {:error, _reason} ->
            {:noreply, state}
        end

      :error ->
        {:noreply, state}
    end
  end

  defp access(principal, {:room, room}), do: Jidoka.get_chat_room(principal, room)

  defp access(principal, {:turn, room, agent, turn}),
    do: Jidoka.get_chat_turn(principal, room, agent, turn)

  # The catalog checked the grant on this Agent when the caller subscribed.
  defp access(_principal, {:work, agent}), do: {:ok, agent}

  defp listen(principal, {:room, room}), do: Jidoka.subscribe_chat(principal, room)
  defp listen(_principal, {:work, agent}), do: Jidoka.subscribe_agent_work(agent)

  defp listen(principal, {:turn, room, agent, turn}),
    do: Jidoka.subscribe_chat_turn(principal, room, agent, turn)

  defp remove(state, topic) do
    :ok = unlisten(state.principal, topic)
    update_in(state.topics, &Map.delete(&1, topic))
  end

  defp unlisten(principal, {:room, room}), do: Jidoka.unsubscribe_chat(principal, room)
  defp unlisten(_principal, {:work, agent}), do: Jidoka.unsubscribe_agent_work(agent)
  defp unlisten(_principal, {:turn, _room, _agent, turn}), do: Jidoka.unsubscribe_chat_turn(turn)

  defp event({:room, room}, id),
    do: ChatChanged.new!(%{"room_id" => room, "subscription_id" => id})

  defp event({:turn, room, agent, turn}, id) do
    ChatTurnChanged.new!(%{
      "room_id" => room,
      "agent_id" => agent,
      "turn_id" => turn,
      "subscription_id" => id
    })
  end
end
