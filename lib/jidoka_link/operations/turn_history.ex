defmodule JidokaLink.Operations.TurnHistory do
  @moduledoc false

  alias Jido.Joi
  alias JidokaLink.Operation

  @id Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.required()
  @agent Joi.string() |> Joi.min(1) |> Joi.max(64) |> Joi.optional()
  @limit Joi.integer() |> Joi.min(1) |> Joi.max(10) |> Joi.optional()
  @position Joi.integer() |> Joi.min(0) |> Joi.max(2_147_483_647) |> Joi.optional()

  @published [
    Operation.published(__ENV__, :search,
      id: "chat.turns.search",
      kind: "query",
      version: 1,
      description:
        "Find saved Agent messages and tool results by literal text. Set agent_id to search an Agent’s full history.",
      target: "room_id",
      schema:
        Joi.object(
          %{
            "room_id" => @id,
            "terms" => Joi.string() |> Joi.min(1) |> Joi.max(160) |> Joi.required(),
            "agent_id" => @agent,
            "limit" => @limit,
            "offset" => @position
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :read,
      id: "chat.turns.read",
      kind: "query",
      version: 1,
      description:
        "Read saved Turn text in Session order. Use the sequence and byte cursors to continue.",
      target: "room_id",
      schema:
        Joi.object(
          %{
            "room_id" => @id,
            "session_id" => @id,
            "agent_id" => @agent,
            "limit" => @limit,
            "from_sequence" => @position,
            "text_offset" => @position
          },
          unrecognized_keys: :error
        )
    )
  ]

  @doc "Lists the published Turn history queries."
  def operations, do: [published: @published]

  @doc "Runs a history query with the current Link principal."
  def run(:search, %{"room_id" => room_id} = input, %{principal: caller}),
    do: serialize(Jidoka.search_turn_history(caller, room_id, input))

  def run(:read, %{"room_id" => room_id} = input, %{principal: caller}),
    do: serialize(Jidoka.read_turn_history(caller, room_id, input))

  defp serialize({:ok, page}) do
    page = Map.update!(page, :entries, &Enum.map(&1, fn entry -> stringify(entry) end))
    {:ok, stringify(page)}
  end

  defp serialize({:error, :invalid_turn_history_query}), do: {:error, :invalid_input}
  defp serialize({:error, :forbidden}), do: {:error, :forbidden}

  defp serialize({:error, code}) when code in [:room_not_found, :history_unavailable],
    do: {:error, %{"code" => Atom.to_string(code)}}

  defp serialize({:error, _reason}), do: {:error, %{"code" => "operation_failed"}}

  defp stringify(map), do: Map.new(map, fn {key, value} -> {Atom.to_string(key), value} end)
end
