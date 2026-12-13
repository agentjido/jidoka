defmodule Jidoka.Inference.Connection do
  @moduledoc false

  # Only host configuration grants an Agent revision access to an account.
  # Connections are keyed independently so removal revokes all their grants.
  def bind_context(agent, version, context) do
    grants = Application.get_env(:jidoka, :inference_bindings, %{})
    context = Map.delete(context, :jido_ai_inference_binding)

    case Map.fetch(grants, agent) do
      :error ->
        {:ok, context}

      {:ok, versions} when is_map(versions) ->
        ref = Map.get(versions, version)

        with {:ok, _, _} <- resolve(ref) do
          {:ok,
           Map.merge(context, %{
             jido_ai_inference_binding: ref,
             jido_ai_inference_client: Jidoka.Inference.Client
           })}
        end

      _ ->
        {:error, :inference_connection_unavailable}
    end
  end

  # A bound model cannot override transport settings or use a provider's
  # default credential. Resolve the secret again after every wait or retry.
  @options ~w(telemetry tools tool_choice temperature max_tokens max_completion_tokens top_p
    stop seed presence_penalty frequency_penalty reasoning_effort total_timeout
    receive_timeout output output_schema output_validation response_format)a

  def options(ref, model, opts) do
    with {:ok, allowed, key} <- resolve(ref),
         true <- is_binary(model) and model in allowed,
         true <- Keyword.keyword?(opts) and Keyword.keys(opts) -- @options == [] do
      {:ok, Keyword.put(opts, :api_key, key)}
    else
      false -> {:error, :inference_connection_denied}
      error -> error
    end
  end

  defp resolve({id, version} = ref)
       when is_binary(id) and byte_size(id) in 1..255 and
              is_integer(version) and version in 1..2_147_483_647 do
    with true <- String.valid?(id),
         %{} = connections <- Application.get_env(:jidoka, :inference_connections, %{}),
         %{models: models, api_key_env: name} when is_list(models) and is_binary(name) <-
           Map.get(connections, ref),
         key when is_binary(key) <- System.get_env(name),
         false <- String.trim(key) == "" do
      {:ok, models, key}
    else
      _ -> {:error, :inference_connection_unavailable}
    end
  end

  defp resolve(_), do: {:error, :inference_connection_unavailable}
end
