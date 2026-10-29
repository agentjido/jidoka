defmodule JidokaTest.CapabilityWithoutDefinition do
  @moduledoc false
end

defmodule JidokaTest.CapabilityInvalidDefinition do
  @moduledoc false
  def definition, do: :invalid
end

defmodule JidokaTest.CapabilityFalseDefinition do
  @moduledoc false
  def definition, do: %Jido.Agent{name: "invalid"}
end

defmodule JidokaTest.CapabilityRaisingDefinition do
  @moduledoc false
  def definition, do: raise("invalid Agent definition")
end

defmodule JidokaTest.CapabilityThrowingDefinition do
  @moduledoc false
  def definition, do: throw(:invalid_agent_definition)
end

defmodule JidokaTest.InvalidSchemaCapability do
  @moduledoc false
  def schema, do: :invalid
end
