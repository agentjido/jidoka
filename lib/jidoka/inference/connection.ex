defmodule Jidoka.Inference.Connection do
  @moduledoc false

  alias Jidoka.Inference.Credentials.Accounts

  @doc "Binds a saved selection or a host grant. Reject ambiguous and missing grants."
  def bind_context(agent, version, context, selected) do
    grants = Application.get_env(:jidoka, :inference_bindings, %{})
    context = Map.delete(context, :jido_ai_inference_binding)

    case {Map.fetch(grants, agent), selected} do
      {:error, nil} ->
        {:ok, context}

      {:error, "owner:" <> _ = id} ->
        bind(context, {id, 1})

      {{:ok, versions}, nil} when is_map(versions) ->
        case Map.get(versions, version) do
          {"owner:" <> _, _} -> {:error, :inference_connection_denied}
          ref -> bind(context, ref)
        end

      _ ->
        {:error, :inference_connection_unavailable}
    end
  end

  defp bind(context, ref) do
    with {:ok, _, _} <- resolve(ref) do
      {:ok,
       Map.merge(context, %{
         jido_ai_inference_binding: ref,
         jido_ai_inference_client: Jidoka.Inference.Client
       })}
    end
  end

  @options ~w(telemetry tools tool_choice temperature max_tokens max_completion_tokens top_p
    stop seed presence_penalty frequency_penalty reasoning_effort total_timeout
    receive_timeout output output_schema output_validation response_format)a

  @doc """
  Checks the model and request options and reads the current key for one attempt.

  Resolve the key after each wait or retry. Pass the result directly to ReqLLM.
  Never save the options in the Turn or include them in a trace.
  """
  @spec options({String.t(), pos_integer()}, term(), keyword()) ::
          {:ok, keyword()}
          | {:error, :inference_connection_denied | :inference_connection_unavailable}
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

  defp resolve({"owner:" <> _ = id, 1}), do: Accounts.resolve(id)
  defp resolve({"owner:" <> _, _}), do: {:error, :inference_connection_unavailable}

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
