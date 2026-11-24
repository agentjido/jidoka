defmodule JidokaLinkTest.BoundaryTest do
  use ExUnit.Case, async: true

  alias JidokaLink.BrowserAuth

  test "Link exports its root and browser authentication adapter" do
    assert [%{opts: opts}] = JidokaLink.__info__(:attributes)[Boundary]
    assert opts[:top_level?]
    assert Enum.map(opts[:exports], &Module.concat(JidokaLink, &1)) == [BrowserAuth]
  end

  test "Web has Link as its only application boundary dependency" do
    assert [%{opts: opts}] = :"Elixir.JidokaWeb".__info__(:attributes)[Boundary]
    assert opts[:deps] == [JidokaLink]
    assert opts[:check][:aliases]
  end

  test "Link tests call the public boundary for all product behavior" do
    for file <- Path.wildcard(Path.join(__DIR__, "**/*.{ex,exs}")) do
      ast = file |> File.read!() |> Code.string_to_quoted!(file: file)

      {_, references} =
        Macro.prewalk(ast, [], fn
          {:__aliases__, _, parts} = node, acc ->
            {node, [Enum.drop_while(parts, &(&1 == :"Elixir")) | acc]}

          node, acc ->
            {node, acc}
        end)

      assert Enum.filter(references, &backend_reference?/1) == [], file
    end
  end

  defp backend_reference?([:JidokaLink, :BrowserAuth]), do: false
  defp backend_reference?([:JidokaLink, _module | _]), do: true
  defp backend_reference?([:Jidoka, :StorageCase]), do: false
  defp backend_reference?([root | _]) when root in [:Jidoka, :JidokaWeb], do: true
  defp backend_reference?(_reference), do: false
end
