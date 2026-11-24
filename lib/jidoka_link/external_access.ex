defmodule JidokaLink.ExternalAccess do
  @moduledoc false

  def context(token) when is_binary(token) and byte_size(token) in 32..512 do
    clients = Application.fetch_env!(:jidoka, :link_clients)

    case Enum.filter(clients, &match_token?(&1, token)) do
      [%{"id" => id, "grants" => grants}]
      when is_binary(id) and byte_size(id) in 1..64 and is_map(grants) ->
        grants =
          for {operation, targets} <- grants,
              is_binary(operation) and is_list(targets),
              target <- targets,
              is_binary(target) and target != "",
              into: MapSet.new() do
            {operation, target}
          end

        {:ok, %{principal: {:agent, id}, grants: grants}}

      _other ->
        {:error, :unauthorized}
    end
  end

  def context(_token), do: {:error, :unauthorized}

  defp match_token?(%{"token" => expected}, token) when is_binary(expected),
    do: Plug.Crypto.secure_compare(expected, token)

  defp match_token?(_client, _token), do: false
end
