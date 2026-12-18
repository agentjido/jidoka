defmodule JidokaTest.Integration.Inference do
  @moduledoc "Selects a fixture or a live model for synchronous Signal integration tests."

  @model_env "JIDOKA_INTEGRATION_MODEL"
  @lmstudio_url_env "JIDOKA_INTEGRATION_LMSTUDIO_URL"
  @fixture_model "openai:gpt-5-mini"

  def setup(%{async: false, fixture_only: true} = tags) do
    {:ok, inference: setup_fixture(tags)}
  end

  def setup(%{async: false} = tags) do
    inference =
      case System.fetch_env(@model_env) do
        :error -> setup_fixture(tags)
        {:ok, model} -> setup_live(String.trim(model))
      end

    {:ok, inference: inference}
  end

  defp setup_fixture(tags) do
    replies = Map.fetch!(tags, :model_replies)
    calls = :counters.new(1, [])
    Mimic.set_mimic_global(tags)

    Mimic.stub(ReqLLM, :generate_text, fn model, context, _options ->
      :counters.add(calls, 1, 1)
      fixture_reply(model, context, replies)
    end)

    Mimic.stub(ReqLLM, :stream_text, fn model, context, _options ->
      :counters.add(calls, 1, 1)

      with {:ok, reply} <- fixture_reply(model, context, replies) do
        JidokaTest.InferenceStream.reply(model, context, reply.finish_reason, reply.message)
      end
    end)

    %{model: @fixture_model, event_timeout: 5_000, calls: fn -> :counters.get(calls, 1) end}
  end

  defp setup_live(model) do
    case String.split(model, ":", parts: 2) do
      [provider, id] when provider != "" and id != "" ->
        configure_provider(provider)
        %{model: model, event_timeout: 45_000}

      _other ->
        raise ArgumentError, "Set #{@model_env} to provider:model-id for a live run."
    end
  end

  defp configure_provider("lmstudio") do
    if url = System.get_env(@lmstudio_url_env) do
      previous = Application.fetch_env(:req_llm, :lmstudio)
      config = Application.get_env(:req_llm, :lmstudio, [])
      Application.put_env(:req_llm, :lmstudio, Keyword.put(config, :base_url, url))

      ExUnit.Callbacks.on_exit(fn ->
        restore_provider(previous)
      end)
    end
  end

  defp configure_provider(_provider), do: :ok

  defp restore_provider(previous) do
    case previous do
      {:ok, config} -> Application.put_env(:req_llm, :lmstudio, config)
      :error -> Application.delete_env(:req_llm, :lmstudio)
    end
  end

  defp fixture_reply(model, context, replies) do
    parts =
      context
      |> ReqLLM.Context.to_list()
      |> Enum.reverse()
      |> Enum.find_value([], fn
        %{role: :user, content: parts} -> parts
        _other -> nil
      end)

    text = for %{type: :text, text: text} when is_binary(text) <- parts, do: text

    case Enum.find(replies, fn {prompt, _reply} ->
           Enum.any?(text, &String.contains?(&1, prompt))
         end) do
      {_prompt, reply} ->
        {:ok,
         %ReqLLM.Response{
           id: Jido.Id.uuid7(),
           model: model,
           context: context,
           finish_reason: :stop,
           message: ReqLLM.Context.assistant(reply)
         }}

      nil ->
        {:error, :unexpected_fixture_prompt}
    end
  end
end
