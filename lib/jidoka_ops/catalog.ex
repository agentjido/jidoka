defmodule JidokaOps.Catalog do
  @moduledoc "The immutable catalog of operations that JidokaOps can expose."

  alias JidokaOps.Actions.Signals.{Claim, Send}
  alias JidokaOps.Operation
  alias JidokaOps.Operations.{ConnectCatalog, Signals}

  @read_annotations %{
    "readOnlyHint" => true,
    "destructiveHint" => false,
    "idempotentHint" => true,
    "openWorldHint" => false
  }

  @catalog_filters %{
    "limit" => %{"type" => "integer", "minimum" => 1, "maximum" => 200},
    "offset" => %{"type" => "integer", "minimum" => 0},
    "provider" => %{"type" => "string", "minLength" => 1},
    "type" => %{"type" => "string", "enum" => ["action", "trigger"]}
  }

  @operations [
    %Operation{
      id: "jido-connect/catalog/list",
      vsn: 1,
      name: "List Jido Connect catalog items",
      description: "List Jido Connect catalog items without executing them.",
      handler: {ConnectCatalog, :list},
      principals: [:owner],
      surfaces: %{
        mcp: %{
          name: "catalog.list",
          input_schema: %{
            "type" => "object",
            "properties" => @catalog_filters,
            "additionalProperties" => false
          },
          annotations: @read_annotations
        }
      },
      effect: :read,
      risk: :low
    },
    %Operation{
      id: "jido-connect/catalog/search",
      vsn: 1,
      name: "Search Jido Connect catalog items",
      description: "Search Jido Connect catalog items without executing them.",
      handler: {ConnectCatalog, :search},
      principals: [:owner],
      surfaces: %{
        mcp: %{
          name: "catalog.search",
          input_schema: %{
            "type" => "object",
            "properties" =>
              Map.put(@catalog_filters, "query", %{
                "type" => "string",
                "minLength" => 1
              }),
            "required" => ["query"],
            "additionalProperties" => false
          },
          annotations: @read_annotations
        }
      },
      effect: :read,
      risk: :low
    },
    %Operation{
      id: "jido-connect/catalog/get",
      vsn: 1,
      name: "Get one Jido Connect catalog item",
      description: "Get the complete public description for one Jido Connect catalog item.",
      handler: {ConnectCatalog, :get},
      principals: [:owner],
      surfaces: %{
        mcp: %{
          name: "catalog.get",
          input_schema: %{
            "type" => "object",
            "properties" => %{
              "ref" => %{
                "type" => "string",
                "minLength" => 1,
                "description" => "Stable provider, kind, and operation reference."
              }
            },
            "required" => ["ref"],
            "additionalProperties" => false
          },
          annotations: @read_annotations
        }
      },
      effect: :read,
      risk: :low
    },
    %Operation{
      id: "jidoka/ops/signals/send",
      vsn: 1,
      name: "Send a Signal",
      description: "Put one Signal into another Agent's durable Ingress queue.",
      handler: {Signals, :send},
      principals: [:agent],
      surfaces: %{
        jido_action: %{name: "send_signal", module: Send}
      },
      effect: :write,
      risk: :medium
    },
    %Operation{
      id: "jidoka/ops/signals/claim",
      vsn: 1,
      name: "Claim the next Signal",
      description: "Claim the next available Signal from the current Agent's Ingress queue.",
      handler: {Signals, :claim},
      principals: [:agent],
      surfaces: %{
        jido_action: %{name: "claim_signal", module: Claim}
      },
      effect: :write,
      risk: :medium
    }
  ]

  @operations_by_reference Map.new(@operations, &{{&1.id, &1.vsn}, &1})

  @type surface :: Operation.surface()

  @spec list() :: [Operation.t()]
  def list, do: @operations

  @spec list(surface()) :: [Operation.t()]
  def list(surface) when surface in [:jido_action, :mcp] do
    Enum.filter(@operations, &Operation.available_on?(&1, surface))
  end

  @spec fetch(Operation.operation_reference()) ::
          {:ok, Operation.t()} | {:error, :unknown_operation}
  def fetch({id, vsn}) when is_binary(id) and is_integer(vsn) and vsn > 0 do
    case Map.fetch(@operations_by_reference, {id, vsn}) do
      {:ok, operation} -> {:ok, operation}
      :error -> {:error, :unknown_operation}
    end
  end

  def fetch(id) when is_binary(id) do
    case @operations
         |> Enum.filter(&(&1.id == id))
         |> Enum.sort_by(& &1.vsn)
         |> List.last() do
      %Operation{} = operation -> {:ok, operation}
      nil -> {:error, :unknown_operation}
    end
  end

  def fetch(_reference), do: {:error, :unknown_operation}

  @spec fetch_surface(surface(), String.t()) ::
          {:ok, Operation.t()} | {:error, :unknown_operation}
  def fetch_surface(surface, name)
      when surface in [:jido_action, :mcp] and is_binary(name) do
    case Enum.find(list(surface), &(Operation.surface_name(&1, surface) == name)) do
      %Operation{} = operation -> {:ok, operation}
      nil -> {:error, :unknown_operation}
    end
  end

  def fetch_surface(_surface, _name), do: {:error, :unknown_operation}
end
