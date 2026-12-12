defmodule JidokaLinkTest.BoundaryTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias JidokaLink.BrowserAuth

  test "Link exports its root, framework adapters, and operation declaration" do
    opts = boundary_options(JidokaLink)
    assert opts[:top_level?]

    assert Enum.map(opts[:exports], &Module.concat(JidokaLink, &1)) ==
             [BrowserAuth, JidokaLink.MCP, JidokaLink.ACP, JidokaLink.A2A, JidokaLink.Operation]
  end

  test "Web depends on Link and the Admin routing entry points" do
    opts = boundary_options(:"Elixir.JidokaWeb")
    assert opts[:top_level?]
    assert opts[:deps] == [JidokaLink, JidokaAdmin]
    assert opts[:check][:out]
    assert opts[:check][:aliases]
    assert Keyword.get(opts, :dirty_xrefs, []) == []
  end

  test "Admin exports only the entry points used by the router" do
    opts = boundary_options(JidokaAdmin)
    assert opts[:top_level?]
    assert opts[:deps] == [:"Elixir.Jidoka", JidokaLink]

    assert opts[:exports] == [
             Routes,
             Auth,
             AdminLive,
             ContextLive,
             CapabilityLive,
             DiagnosticsLive,
             DiagnosticDownload
           ]
  end

  test "Link tests use the public boundary and protocol callbacks for product behavior" do
    callbacks = %{
      "acp_handler_test.exs" => [:JidokaLink, :ACP, :Handler],
      "acp_socket_test.exs" => [:JidokaLink, :ACP, :Socket],
      "mcp_test.exs" => [:JidokaLink, :MCP, :Handler]
    }

    for file <- Path.wildcard(Path.join(__DIR__, "**/*.{ex,exs}")) do
      callback = callbacks[Path.basename(file)]
      references = aliases_in(file, allow_mock_targets?: true)
      assert Enum.filter(references, &(&1 != callback and backend_reference?(&1))) == [], file
    end
  end

  test "Signal integration tests use the public Link interface for product behavior" do
    for path <- ["../integration/**/*.{ex,exs}", "../support/integration/**/*.{ex,exs}"],
        file <- Path.wildcard(Path.join(__DIR__, path)) do
      assert Enum.filter(aliases_in(file), fn
               [:JidokaLink, _module | _] -> true
               reference -> backend_reference?(reference)
             end) == [],
             file
    end
  end

  test "protocol adapters do not call backend modules or Link operation handlers" do
    root = Path.expand("../../lib/jidoka_link", __DIR__)
    entry_points = Enum.map(~w(mcp acp a2a), &Path.join(root, &1 <> ".ex"))
    support_modules = Path.wildcard(Path.join(root, "{mcp,acp,a2a,adapters}/**/*.ex"))

    for file <- entry_points ++ support_modules do
      assert Enum.filter(aliases_in(file), &protocol_backend_reference?/1) == [], file
    end
  end

  defp boundary_options(module) do
    beam = Application.app_dir(:jidoka, "ebin/#{module}.beam")

    assert {:ok, {^module, [attributes: attributes]}} =
             :beam_lib.chunks(String.to_charlist(beam), [:attributes])

    assert [%{opts: opts}] = attributes[Boundary]
    opts
  end

  defp aliases_in(file, opts \\ []) do
    ast = file |> File.read!() |> Code.string_to_quoted!(file: file)
    ast = if opts[:allow_mock_targets?], do: without_mock_targets(ast), else: ast

    {_, references} =
      Macro.prewalk(ast, [], fn
        {:__aliases__, _, parts} = node, acc ->
          {node, [Enum.drop_while(parts, &(&1 == :"Elixir")) | acc]}

        node, acc ->
          {node, acc}
      end)

    references
  end

  defp without_mock_targets(ast) do
    Macro.prewalk(ast, fn
      {{:., _, [{:__aliases__, _, [:Mimic]}, function]} = call, meta, [_target | args]}
      when function in [:copy, :expect, :reject, :stub] ->
        {call, meta, args}

      node ->
        node
    end)
  end

  defp protocol_backend_reference?([root | _]) when root in [:Jidoka, :JidokaWeb], do: true
  defp protocol_backend_reference?([:JidokaLink, :Operations | _]), do: true
  defp protocol_backend_reference?(_reference), do: false

  defp backend_reference?([:JidokaLink, :BrowserAuth]), do: false
  defp backend_reference?([:JidokaLink, :MCP]), do: false
  defp backend_reference?([:JidokaLink, :ACP]), do: false
  defp backend_reference?([:JidokaLink, :A2A]), do: false
  defp backend_reference?([:JidokaLink, :Operation]), do: false
  defp backend_reference?([:JidokaLink, _module | _]), do: true
  defp backend_reference?([:Jidoka, :StorageCase]), do: false
  defp backend_reference?([root | _]) when root in [:Jidoka, :JidokaWeb], do: true
  defp backend_reference?(_reference), do: false
end
