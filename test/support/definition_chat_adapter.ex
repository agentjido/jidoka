defmodule JidokaTest.DefinitionChatAdapter do
  @moduledoc false

  @behaviour Jido.Chat.Adapter

  @impl true
  def channel_type, do: :test

  @impl true
  def capabilities, do: %{send_message: :native}

  @impl true
  def invoke(_client, _request, _opts), do: {:error, :test_adapter}

  @impl true
  def normalize(_client, _input, _opts), do: {:error, :test_adapter}
end
