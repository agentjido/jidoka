defmodule Jidoka.Agents.Actions.RunLua do
  @moduledoc """
  Runs a bounded Lua script with registered host operations.

  Use `link.catalog.search` to find published Link operations. Select modules
  with `:link_operation_modules` and grant operations with `:lua_link_grants`.
  For local callbacks, use `:lua_operations` and `:lua_grants`.

  Lua calls `call(name, json_object)` and receives a JSON string or nil and a
  code. The Action supplies the runtime Agent identity and grants, together
  with the turn and tool call IDs. Scripts cannot select these values.
  """

  alias Jido.Joi
  alias Jidoka.Agents.LuaRunner

  @callback call(String.t(), map(), map()) :: {:ok, term()} | {:error, atom() | String.t()}

  @bytes 16_384
  @script_bytes 4_096
  @call_limit 6

  use Jido.Action,
    id: "jidoka/actions/run-lua",
    name: "run_lua",
    description:
      "Run Lua. Use call(name, json_object) and return one short string. " <>
        "Use call(\"link.catalog.search\", \"{}\") to find Link operations.",
    schema:
      Joi.object(
        %{script: Joi.string() |> Joi.min(1) |> Joi.max(@script_bytes) |> Joi.required()},
        unrecognized_keys: :error
      )

  @impl Jido.Action
  def run(%{script: script}, %{agent_id: id} = context)
      when is_binary(id) and is_binary(script) and byte_size(script) in 1..@script_bytes do
    if String.valid?(script) do
      caller =
        context
        |> Map.take([:turn_id, :jido_tool_call_id])
        |> Map.put(:principal, {:agent, id})
        |> Map.put(:grants, MapSet.new(Application.get_env(:jidoka, :lua_grants, %{})[id] || []))

      LuaRunner.evaluate([timeout: 12_000, heap_words: 2_000_000], fn ->
        evaluate(script, caller)
      end)
    else
      {:error, :invalid_lua_script}
    end
  end

  def run(_params, _context), do: {:error, :invalid_lua_script_or_identity}

  defp evaluate(script, caller) do
    operations = Application.get_env(:jidoka, :lua_operations, %{})

    lua =
      LuaRunner.new(@bytes)
      |> Lua.put_private(:operations, [])
      |> Lua.set!("call", fn args, state ->
        LuaRunner.call(args, state, @call_limit, &host_call(&1, &2, operations, caller))
      end)

    case Lua.eval!(lua, script) do
      {[text], lua} when is_binary(text) and byte_size(text) <= @bytes ->
        if String.valid?(text) do
          {:ok,
           %{"text" => text, "lua_calls" => Enum.reverse(Lua.get_private!(lua, :operations))}}
        else
          {:error, :invalid_lua_output}
        end

      _other ->
        {:error, :invalid_lua_output}
    end
  rescue
    _error in Lua.CompilerException -> {:error, :invalid_lua_script}
    _error in Lua.RuntimeException -> {:error, :lua_execution_failed}
  end

  defp host_call([name, json], lua, operations, caller)
       when is_binary(name) and is_binary(json) and byte_size(json) <= @bytes do
    with {:ok, %{} = args} <- Jason.decode(json),
         {:called, result} <- call_operation(name, args, operations, caller) do
      result = encode(result)
      status = if match?([_value], result), do: "ok", else: "error"
      calls = Lua.get_private!(lua, :operations)
      {result, Lua.put_private(lua, :operations, [%{"name" => name, "status" => status} | calls])}
    else
      _invalid -> {[nil, "operation_denied_or_invalid_arguments"], lua}
    end
  end

  defp host_call(_args, lua, _operations, _caller), do: {[nil, "invalid_arguments"], lua}

  defp call_operation(name, args, operations, caller) do
    case Map.fetch(operations, name) do
      {:ok, module} ->
        if MapSet.member?(caller.grants, name), do: {:called, module.call(name, args, caller)}

      :error ->
        call_link(name, args, caller)
    end
  end

  defp call_link(name, args, %{principal: {:agent, id}} = caller) do
    operation = if name == "link.catalog.search", do: "catalog.search", else: name
    trace = Map.take(caller, [:turn_id, :jido_tool_call_id])
    link = Application.fetch_env!(:jidoka, :lua_link)

    case link.lua_call(id, operation, args, trace) do
      {:error, :unknown_operation} -> :denied
      {:error, %{"code" => code}} when code in ["forbidden", "unknown_operation"] -> :denied
      {:error, %{"code" => code}} -> {:called, {:error, code}}
      result -> {:called, result}
    end
  end

  defp encode({:ok, value}) do
    case Jason.encode(value) do
      {:ok, json} when byte_size(json) <= @bytes -> [json]
      _invalid -> [nil, "operation_output_unavailable"]
    end
  end

  defp encode({:error, code}) when is_atom(code), do: [nil, Atom.to_string(code)]
  defp encode({:error, code}) when is_binary(code) and byte_size(code) <= 128, do: [nil, code]
  defp encode(_error), do: [nil, "operation_failed"]
end
