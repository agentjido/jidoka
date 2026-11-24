defmodule JidokaTest.DefinitionFixtures do
  @moduledoc false

  def document(id, name) do
    {:ok, preview} = Jidoka.preview_agent_definition({:new, %{"id" => id, "name" => name}})
    preview.document
  end
end
