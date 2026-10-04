defmodule Jidoka.CodecRegistry do
  @moduledoc """
  The stable Codec Registry for the Jidoka Jido instance.

  It combines Jidoka's approved capability entries with the entries required
  by Jido AI. Stored data cannot add or change these mappings.
  """

  @behaviour Jido.Codec.Registry.Provider

  alias Jido.Codec.Registry
  alias Jidoka.Capabilities

  @doc "Returns the stable Registry used for durable Jidoka records."
  @impl true
  def registry do
    app_entries = Capabilities.codec_entries()

    Jido.AI.Codec.registry_entries()
    |> prefer(app_entries)
    |> Map.merge(app_entries)
    |> Registry.new!()
  end

  defp prefer(library_entries, preferred_entries) do
    Map.new(library_entries, fn {id, entry} ->
      case Enum.find(preferred_entries, fn {_preferred_id, preferred_entry} ->
             preferred_entry === entry
           end) do
        {preferred_id, _entry} -> {id, {:alias, preferred_id}}
        nil -> {id, entry}
      end
    end)
  end
end
