defmodule JidokaLink.MCP.Handler do
  @moduledoc false

  use Arbor.MCP.Server.Handler

  alias Arbor.MCP.Error
  alias Arbor.MCP.Protocol.Initialize
  alias Arbor.MCP.Server.Context
  alias Jido.Signal
  alias JidokaLink.Catalog

  @tool_ids ~w(agents.get agents.create agents.revise)

  @impl true
  def handle_initialize(params, state) do
    result =
      Initialize.build_initialize_result(params, %{
        serverInfo: %{name: "Jidoka", version: "1.0.0"},
        capabilities: %{tools: %{}}
      })

    {:ok, result, state}
  end

  @impl true
  def handle_list_tools(_cursor, state) do
    case catalog() do
      {:ok, _context, items} ->
        {:ok, Enum.map(items, &tool/1), nil, state}

      {:error, _reason} ->
        {:error, "Link catalog unavailable", state}
    end
  end

  @impl true
  def handle_call_tool(name, arguments, state) do
    with {:ok, context, items} <- catalog(),
         %{"type" => type, "dataschema" => schema} <- Enum.find(items, &(&1["id"] == name)),
         {:ok, %Signal{data: reply}} <- request(context, type, schema, arguments),
         true <- JidokaLink.credential_active?(context) do
      {:ok, tool_result(reply), state}
    else
      nil -> {:error, Error.protocol_error(-32_602, "Unknown tool"), state}
      false -> {:error, "Link credential expired or was revoked", state}
      {:error, _reason} -> {:error, "Link request failed", state}
    end
  end

  defp catalog do
    with %{application_context: %{principal: _principal} = context} <- Context.current(),
         true <- JidokaLink.credential_active?(context),
         {:ok, signal} <- Catalog.request_signal("catalog.search", %{}, "/jidoka/link/mcp"),
         {:ok, %Signal{data: %{"result" => %{"items" => items}}}} <-
           JidokaLink.handle(context, signal) do
      {:ok, context, Enum.filter(items, &(&1["id"] in @tool_ids))}
    else
      _other -> {:error, :catalog_unavailable}
    end
  end

  defp request(context, type, schema, arguments) do
    signal = Signal.new!(type, arguments, source: "/jidoka/link/mcp", dataschema: schema)
    JidokaLink.handle(context, signal)
  end

  defp tool(item) do
    %{
      name: item["id"],
      description: item["description"],
      inputSchema: item["input_schema"]
    }
  end

  defp tool_result(%{"status" => "ok", "result" => result}), do: result(result, false)
  defp tool_result(%{"status" => "error", "error" => error}), do: result(error, true)

  defp result(data, error?) do
    %{
      content: [%{type: "text", text: JSON.encode!(data)}],
      structuredContent: data,
      isError: error?
    }
  end
end
