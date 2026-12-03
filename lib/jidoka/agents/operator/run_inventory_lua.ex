defmodule Jidoka.Agents.Operator.RunInventoryLua do
  @moduledoc false

  alias Jido.Joi
  alias Jido.Signal
  alias Jido.Signal.Dispatch
  alias Jidoka.Agents.Operator.{Recall, Remember}

  @script_bytes 4_096
  @output_bytes 4_096
  @call_limit 8
  @timeout_ms 2_000
  @heap_words 1_000_000

  # Old checkpoints can still call this module. RunLua owns the public catalog ID.
  use Jido.Action,
    id: "jidoka/agents/operator/run-inventory-lua-legacy",
    name: "run_lua",
    description:
      "Inspect and act on Jidoka. Use call(operation_id, arguments) as a Link client. " <>
        "On error it returns nil and a code. Find operations and their arguments with catalog.search {text = ...}. " <>
        "Use at most eight host calls and return one short string, number, or table.",
    schema:
      Joi.object(
        %{script: Joi.string() |> Joi.min(1) |> Joi.max(@script_bytes) |> Joi.required()},
        unrecognized_keys: :error
      )

  @impl Jido.Action
  def run(%{script: script}, %{agent_id: "operator"} = context) do
    if is_binary(script) and byte_size(script) in 1..@script_bytes and String.valid?(script) do
      evaluate_with_progress(script, context)
    else
      {:error, :invalid_lua_script}
    end
  end

  def run(_params, _context), do: {:error, :operator_identity_required}

  defp evaluate_with_progress(
         script,
         %{jidoka_operator_dm_id: room, jido_ai_dispatch: dispatch} = context
       )
       when is_binary(room) do
    call = %{id: Jido.Id.uuid7(), script: script, status: :running}
    started = System.monotonic_time(:millisecond)
    publish_call(dispatch, call)
    result = evaluate_bounded(script, context)

    finished =
      case result do
        {:ok, %{"text" => text}} -> %{status: :ok, output: text}
        {:ok, %{"text" => text}, _directives} -> %{status: :ok, output: text}
        {:error, reason} -> %{status: :error, error: Atom.to_string(reason)}
      end

    publish_call(
      dispatch,
      call
      |> Map.merge(finished)
      |> Map.put(:duration_ms, System.monotonic_time(:millisecond) - started)
    )

    result
  end

  defp evaluate_with_progress(script, context), do: evaluate_bounded(script, context)

  defp publish_call(dispatch, call) do
    signal = Signal.new!("jidoka.operator.lua.progress", call, source: "/jidoka/operator")
    _result = Dispatch.dispatch(signal, dispatch)
    :ok
  end

  defp evaluate_bounded(script, context) do
    token = make_ref()

    {worker, monitor} =
      :erlang.spawn_opt(
        fn -> exit({token, evaluate(script, context)}) end,
        [:monitor, {:max_heap_size, %{size: @heap_words, kill: true, error_logger: false}}]
      )

    receive do
      {:DOWN, ^monitor, :process, ^worker, {^token, result}} -> result
      {:DOWN, ^monitor, :process, ^worker, :killed} -> {:error, :lua_memory_limit}
      {:DOWN, ^monitor, :process, ^worker, _reason} -> {:error, :lua_execution_failed}
    after
      @timeout_ms ->
        Process.exit(worker, :kill)
        Process.demonitor(monitor, [:flush])
        {:error, :lua_timeout}
    end
  end

  defp evaluate(script, context) do
    room = context[:jidoka_chat_room_id] || context[:jidoka_operator_dm_id]
    trace = Map.take(context, [:turn_id, :jido_tool_call_id])

    lua =
      Lua.new(max_call_depth: 24, max_instructions: 50_000, max_string_bytes: @output_bytes)
      |> remove_globals()
      |> Lua.put_private(:host_calls, 0)
      |> Lua.put_private(:note_directives, [])
      |> Lua.set!(:current_room, room)
      |> Lua.set!(:call, fn args, state ->
        host_call(args, state, &link_call(&1, &2, room, trace))
      end)
      |> install_note_functions(context)

    with {[value], lua} <- Lua.eval!(lua, script, decode: false),
         {:ok, text} <- output(value, lua),
         :ok <- check_output_size(text),
         true <- String.valid?(text) do
      output = %{"text" => text}

      case Lua.get_private!(lua, :note_directives) do
        [] -> {:ok, output}
        directives -> {:ok, output, Enum.reverse(directives)}
      end
    else
      {:error, :lua_output_too_large} = error -> error
      _other -> {:error, :invalid_lua_output}
    end
  rescue
    _error in Lua.CompilerException -> {:error, :invalid_lua_script}
    _error in Lua.RuntimeException -> {:error, :lua_execution_failed}
  end

  defp check_output_size(text) when byte_size(text) <= @output_bytes, do: :ok
  defp check_output_size(_text), do: {:error, :lua_output_too_large}

  defp remove_globals(lua) do
    Enum.reduce(~w(os io file debug package require load loadfile loadstring dofile print
                   collectgarbage getmetatable setmetatable pcall xpcall), lua, fn name, state ->
      Lua.set!(state, name, nil)
    end)
  end

  defp host_call(args, lua, function) do
    used = Lua.get_private!(lua, :host_calls)

    if used < @call_limit do
      function.(args, Lua.put_private(lua, :host_calls, used + 1))
    else
      {[nil, "call_limit"], lua}
    end
  end

  defp link_call([operation, args], lua, room, trace) when is_binary(operation) do
    with true <- String.valid?(operation),
         {:ok, input} when is_map(input) <- json_value(Lua.decode!(lua, args)) do
      link = Application.fetch_env!(:jidoka, :operator_link)
      # Full schemas exceed the script output limit. Summaries are the default here.
      input =
        if operation == "catalog.search", do: Map.put_new(input, "detail", "summary"), else: input

      host_result(link.operator_call(room, operation, input, trace), lua)
    else
      _error -> {[nil, "invalid_input"], lua}
    end
  end

  defp link_call(_args, lua, _room, _trace), do: {[nil, "invalid_input"], lua}

  defp install_note_functions(lua, %{jidoka_operator_dm_id: room} = context)
       when is_binary(room) do
    lua
    |> Lua.set!(:remember_note, fn args, state ->
      host_call(args, state, &remember_note(&1, &2, context))
    end)
    |> Lua.set!(:recall_note, fn args, state ->
      host_call(args, state, &recall_note(&1, &2, context))
    end)
  end

  defp install_note_functions(lua, _context), do: lua

  defp remember_note([key, text], lua, context)
       when is_binary(key) and byte_size(key) in 1..80 and is_binary(text) and
              byte_size(text) in 1..2_000 do
    if String.valid?(key) and String.valid?(text) do
      {:ok, saved, [directive]} = Remember.run(%{key: key, text: text}, context)
      directives = Lua.get_private!(lua, :note_directives)

      lua = Lua.put_private(lua, :note_directives, [directive | directives])
      host_result({:ok, saved}, lua)
    else
      {[nil, "invalid_input"], lua}
    end
  end

  defp remember_note(_args, lua, _context), do: {[nil, "invalid_input"], lua}

  defp recall_note([key], lua, context) when is_binary(key) and byte_size(key) in 1..80 do
    if String.valid?(key) do
      host_result(Recall.run(%{key: key}, context), lua)
    else
      {[nil, "invalid_input"], lua}
    end
  end

  defp recall_note(_args, lua, _context), do: {[nil, "invalid_input"], lua}

  defp host_result({:ok, result}, lua) do
    {value, lua} = Lua.encode!(lua, result)
    {[value], lua}
  end

  defp host_result({:error, %{"code" => code}}, lua), do: {[nil, code], lua}
  defp host_result({:error, code}, lua) when is_atom(code), do: {[nil, Atom.to_string(code)], lua}

  defp output(value, _lua) when is_binary(value), do: {:ok, value}

  defp output(value, lua) do
    case json_value(Lua.decode!(lua, value)) do
      {:ok, result} when is_number(result) or is_map(result) or is_list(result) ->
        Jason.encode(result)

      _unsupported ->
        :error
    end
  end

  defp json_value(value) when is_number(value) or is_boolean(value) or is_nil(value),
    do: {:ok, value}

  defp json_value(value) when is_binary(value) do
    if String.valid?(value), do: {:ok, value}, else: :error
  end

  defp json_value(entries) when is_list(entries) do
    with {:ok, pairs} <- Enum.reduce_while(entries, {:ok, []}, &json_entry/2) do
      entries = Map.new(pairs)

      cond do
        Enum.all?(entries, fn {key, _value} -> is_binary(key) end) ->
          {:ok, entries}

        Enum.all?(1..map_size(entries), &Map.has_key?(entries, &1)) ->
          {:ok, Enum.map(1..map_size(entries), &Map.fetch!(entries, &1))}

        true ->
          :error
      end
    end
  end

  defp json_value(_value), do: :error

  defp json_entry({key, value}, {:ok, entries}) do
    with {:ok, key} when is_binary(key) or is_integer(key) <- json_value(key),
         {:ok, value} <- json_value(value) do
      {:cont, {:ok, [{key, value} | entries]}}
    else
      _error -> {:halt, :error}
    end
  end
end
