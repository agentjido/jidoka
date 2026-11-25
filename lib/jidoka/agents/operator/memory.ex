defmodule Jidoka.Agents.Operator.Memory do
  @moduledoc "Stores room notes in the Operator's durable Agent state."

  alias Jido.{Joi, Memory}
  alias Jido.Memory.Plugin

  use Jido.Plugin, id: "jidoka/agents/operator/memory"

  # Keep the collection schema in code so the Agent document has portable plugin data.
  @collections %{notes: %{schema: Joi.object(%{text: Joi.string()}), max_entries: 64}}

  @impl Jido.Plugin
  def state_spec(_opts), do: Plugin.state_spec(collections: @collections)

  @impl Jido.Plugin
  def directives(_opts), do: Plugin.directives(collections: @collections)

  @impl Jido.Plugin
  def reduce(reduction, _opts), do: Plugin.reduce(reduction, collections: @collections)

  def remember(room, key, text),
    do: Memory.remember(:notes, storage_key(room, key), %{text: text})

  def recall(notes, room, key) do
    key = storage_key(room, key)

    case Enum.find(notes, &(&1.key == key)) do
      %{value: %{text: text}} -> %{found: true, text: text}
      nil -> %{found: false}
    end
  end

  defp storage_key(room, key),
    do: :sha256 |> :crypto.hash(Jason.encode!([room, key])) |> Base.url_encode64(padding: false)
end
