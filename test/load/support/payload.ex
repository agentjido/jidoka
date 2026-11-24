defmodule JidokaTest.Load.Payload do
  @moduledoc false

  def input(round, member), do: bytes("#{round}/#{member}/input", 512)
  def reply(input), do: bytes(input <> "/reply", 2_048)
  def tool(input), do: bytes(input <> "/tool", 8_192)

  def bytes_per_turn(:react), do: 10_752
  def bytes_per_turn(_action), do: 2_560

  defp bytes(seed, size) do
    Enum.map_join(1..div(size, 64), fn block ->
      :sha256 |> :crypto.hash([seed, <<block::16>>]) |> Base.encode16(case: :lower)
    end)
  end
end
