defmodule JidokaLink.ExternalAccess do
  @moduledoc false

  @doc "Builds the context for an external Link principal."
  def context(token) when is_binary(token) and byte_size(token) in 32..512 do
    clients = Application.fetch_env!(:jidoka, :link_clients)

    case Enum.filter(clients, &match_token?(&1, token)) do
      [%{"id" => id, "grants" => grants}]
      when is_binary(id) and byte_size(id) in 1..64 and is_map(grants) ->
        {:ok, %{principal: {:agent, id}, grants: normalize_grants(grants)}}

      _other ->
        {:error, :unauthorized}
    end
  end

  def context(_token), do: {:error, :unauthorized}

  @doc "Reads the grants for the external access configuration."
  def grants_for(id) do
    case Enum.filter(Application.fetch_env!(:jidoka, :link_clients), &match?(%{"id" => ^id}, &1)) do
      [%{"grants" => grants}] when is_map(grants) -> normalize_grants(grants)
      _other -> MapSet.new()
    end
  end

  defp normalize_grants(grants) do
    for {operation, targets} <- grants,
        is_binary(operation) and is_list(targets),
        target <- targets,
        is_binary(target) and target != "",
        into: MapSet.new() do
      {operation, target}
    end
  end

  defp match_token?(%{"token" => expected}, token) when is_binary(expected),
    do: Plug.Crypto.secure_compare(expected, token)

  defp match_token?(_client, _token), do: false
end
