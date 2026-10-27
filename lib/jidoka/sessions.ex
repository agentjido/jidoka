defmodule Jidoka.Sessions do
  @moduledoc """
  Owns durable AI Sessions and ordered Messages.

  Jido AI receives one selected portable Session for each request. Jidoka then
  stores the returned message entries. Jido runtime Turns remain runtime data.
  """

  alias Jidoka.Sessions.Store

  @request_type "jido.ai.request"
  @allowed_create_keys [:metadata, :title]
  @allowed_send_options [:context, :jido, :stream, :timeout]

  @type session_view :: map()

  @doc "Creates one durable Session for an Actor."
  @spec create(String.t(), map() | keyword()) :: {:ok, session_view()} | {:error, term()}
  def create(actor_id, attrs \\ %{})

  def create(actor_id, attrs) do
    with {:ok, attrs} <- create_attributes(attrs),
         {:ok, actor} <- Jidoka.Actors.get(actor_id),
         true <- Enum.any?(actor.derived.operations, &ai_operation?/1) do
      Store.create(actor_id, attrs)
    else
      false -> {:error, :actor_has_no_ai_session}
      {:error, _reason} = error -> error
    end
  end

  @doc "Lists one Actor's durable Sessions."
  @spec list(String.t()) :: {:ok, [session_view()]} | {:error, term()}
  def list(actor_id), do: Store.list(actor_id)

  @doc "Returns one durable Session and its ordered Messages."
  @spec get(String.t()) :: {:ok, session_view()} | {:error, term()}
  def get(session_id), do: Store.get(session_id)

  @doc "Runs one AI request with the selected Session and stores its new Messages."
  @spec send_message(String.t(), String.t(), keyword()) :: term() | {:error, term()}
  def send_message(session_id, input, opts \\ [])

  def send_message(session_id, input, opts)
      when is_binary(session_id) and is_binary(input) and is_list(opts) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- @allowed_send_options == [] do
      case :global.trans({{__MODULE__, :send_message, session_id}, self()}, fn ->
             send_selected_message(session_id, input, opts)
           end) do
        :aborted -> {:error, :session_busy}
        result -> result
      end
    else
      {:error, :invalid_session_options}
    end
  end

  def send_message(_session_id, _input, _opts), do: {:error, :invalid_session_message}

  defp send_selected_message(session_id, input, opts) do
    with input when input != "" <- String.trim(input),
         {:ok, session} <- Store.get(session_id),
         :open <- session.status,
         {:ok, context} <- caller_context(opts),
         selected = selected_session(session),
         context = Map.put(context, :jido_ai_session, selected),
         call_opts = call_options(opts, context),
         request = %{"input" => input, "stream" => Keyword.get(opts, :stream, false)},
         {:ok, response} <-
           Jidoka.Actors.call(session.actor_id, @request_type, request, call_opts),
         ^session_id <- field(response, :session_id),
         entries when is_list(entries) <- field(response, :session_entries),
         {:ok, _session} <- Store.append(session_id, entries) do
      {:ok, response}
    else
      "" -> {:error, :empty_session_message}
      :closed -> {:error, :session_closed}
      nil -> {:error, :missing_session_entries}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_session_response}
    end
  end

  defp create_attributes(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs),
      do: create_attributes(Map.new(attrs)),
      else: {:error, :invalid_session}
  end

  defp create_attributes(attrs) when is_map(attrs) and not is_struct(attrs) do
    attrs = Map.new(attrs, fn {key, value} -> {normalize_create_key(key), value} end)

    if Enum.all?(Map.keys(attrs), &(&1 in @allowed_create_keys)),
      do: {:ok, attrs},
      else: {:error, :invalid_session}
  end

  defp create_attributes(_attrs), do: {:error, :invalid_session}

  defp normalize_create_key("metadata"), do: :metadata
  defp normalize_create_key("title"), do: :title
  defp normalize_create_key(key), do: key

  defp caller_context(opts) do
    case Keyword.get(opts, :context, %{}) do
      context when is_map(context) and not is_struct(context) ->
        if Map.has_key?(context, :jido_ai_session),
          do: {:error, :reserved_session_context},
          else: {:ok, context}

      _context ->
        {:error, :invalid_session_context}
    end
  end

  defp call_options(opts, context) do
    opts
    |> Keyword.take([:jido, :timeout])
    |> Keyword.put(:context, context)
  end

  defp selected_session(session) do
    now = datetime_ms(session.inserted_at)
    thread = Jido.Thread.new(id: "#{session.id}:thread", now: now)

    thread =
      session.messages
      |> Enum.chunk_by(fn message -> message.run_id || {:message, message.id} end)
      |> Enum.reduce(thread, fn messages, current ->
        Jido.Thread.append(current, group_entries(messages))
      end)

    Jido.Session.from_thread(thread,
      id: session.id,
      created_at: now,
      metadata: session.metadata
    )
  end

  defp group_entries(messages) do
    entries =
      Enum.map(messages, fn message ->
        Jido.Thread.Entry.new(
          id: message.id,
          kind: :ai_message,
          payload: message.payload,
          refs: message.refs,
          at: message.occurred_at_ms
        )
      end)

    case List.last(messages) do
      %{run_id: run_id, request_id: request_id, status: status, occurred_at_ms: at}
      when is_binary(run_id) ->
        entries ++
          [
            Jido.Thread.Entry.new(
              id: "outcome:#{run_id}",
              kind: :ai_request_outcome,
              payload: %{"status" => Atom.to_string(status)},
              refs: %{request_id: request_id, run_id: run_id},
              at: at
            )
          ]

      _message ->
        entries
    end
  end

  defp datetime_ms(%DateTime{} = datetime), do: DateTime.to_unix(datetime, :millisecond)

  defp datetime_ms(%NaiveDateTime{} = datetime),
    do: datetime |> DateTime.from_naive!("Etc/UTC") |> datetime_ms()

  defp datetime_ms(_datetime), do: System.system_time(:millisecond)
  defp ai_operation?(%{"signal_type" => @request_type}), do: true
  defp ai_operation?(_operation), do: false

  defp field(map, key) when is_map(map),
    do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp field(_value, _key), do: nil
end
