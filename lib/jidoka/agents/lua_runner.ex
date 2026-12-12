defmodule Jidoka.Agents.LuaRunner do
  @moduledoc false

  @doc "Creates a Lua state with resource limits and no file or process access."
  def new(output_bytes) do
    Lua.new(max_call_depth: 24, max_instructions: 50_000, max_string_bytes: output_bytes)
    |> remove_globals()
    |> Lua.put_private(:host_calls, 0)
  end

  @doc "Counts each host call and rejects calls after the configured limit."
  def call(args, lua, limit, function) do
    used = Lua.get_private!(lua, :host_calls)

    if used < limit do
      function.(args, Lua.put_private(lua, :host_calls, used + 1))
    else
      {[nil, "call_limit"], lua}
    end
  end

  @doc "Runs the script in a monitored process with heap and time limits."
  def evaluate(options, function) do
    token = make_ref()

    {worker, monitor} =
      :erlang.spawn_opt(
        fn -> exit({token, function.()}) end,
        [
          :monitor,
          {:max_heap_size,
           %{size: Keyword.fetch!(options, :heap_words), kill: true, error_logger: false}}
        ]
      )

    receive do
      {:DOWN, ^monitor, :process, ^worker, {^token, result}} -> result
      {:DOWN, ^monitor, :process, ^worker, :killed} -> {:error, :lua_memory_limit}
      {:DOWN, ^monitor, :process, ^worker, _reason} -> {:error, :lua_execution_failed}
    after
      Keyword.fetch!(options, :timeout) ->
        Process.exit(worker, :kill)
        Process.demonitor(monitor, [:flush])
        {:error, :lua_timeout}
    end
  end

  defp remove_globals(lua) do
    Enum.reduce(~w(os io file debug package require load loadfile loadstring dofile print
                   collectgarbage getmetatable setmetatable pcall xpcall), lua, fn name, state ->
      Lua.set!(state, name, nil)
    end)
  end
end
