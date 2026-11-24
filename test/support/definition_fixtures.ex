defmodule JidokaTest.DefinitionFixtures do
  @moduledoc false

  def document(id, name, template \\ nil, fields \\ %{}) do
    fields = Map.merge(fields, %{"id" => id, "name" => name, "template" => template})
    {:ok, preview} = Jidoka.preview_agent_definition({:new, fields})
    preview.document
  end
end
