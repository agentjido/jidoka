defmodule JidokaLink.Catalog.Builtins do
  @moduledoc false

  alias JidokaLink.Catalog.Index

  alias JidokaLink.Operations.{
    Agents,
    Authentication,
    Chat,
    ChatRooms,
    Discovery,
    Inference,
    Onboarding,
    SubscriptionCommands,
    System,
    TurnHistory,
    Work
  }

  # Check the compiled declarations even when the application does not start.
  @after_verify {__MODULE__, :verify!}

  @doc "Checks the built-in operation names and selectors after compilation."
  def verify!(__MODULE__) do
    new!()
    :ok
  end

  # Only immutable, shipped declarations are shared. Host operations and grants
  # live in the supervised catalog's ETS table and disappear when it stops.
  @doc "Returns the built-in catalog and builds it on first access."
  def fetch! do
    case :persistent_term.get(__MODULE__, nil) do
      nil -> refresh!()
      builtins -> builtins
    end
  end

  @doc "Rebuilds the built-in catalog from the installed operation modules."
  def refresh! do
    builtins = new!()
    :persistent_term.put(__MODULE__, builtins)
    builtins
  end

  defp new! do
    operations =
      for {name, modules} <- groups(), module <- List.wrap(modules) do
        {name, module, module.operations()}
      end

    registered =
      for {name, _module, operations} <- operations,
          entry <- Keyword.get(operations, :published, []) do
        {name, entry}
      end

    local =
      for {name, module, operations} <- operations,
          {operation, arity} <- Keyword.get(operations, :local, []) do
        {"#{name}.#{operation}", {module, operation, arity}}
      end

    facades =
      for {name, %{facade: {selector, fields}} = entry} <- registered do
        {{name, selector}, {entry.signal, fields}}
      end

    published =
      for {_name, entry} <- registered do
        transports = if entry.id == "catalog.search", do: [:link, :lua], else: [:link]
        Map.put(entry, :transports, transports)
      end

    %{
      local_by_name: unique!(local, "Duplicate local Link operation name"),
      by_facade: unique!(facades, "Duplicate published Link facade selector"),
      index: Index.new!(published)
    }
  end

  defp unique!(entries, message) do
    map = Map.new(entries)
    if map_size(map) != length(entries), do: raise(ArgumentError, message)
    map
  end

  # Register features explicitly. Each feature controls which operations it exposes.
  defp groups do
    [
      catalog: Discovery,
      agents: Agents,
      authentication: Authentication,
      chat: [Chat, ChatRooms, TurnHistory],
      inference: Inference,
      onboarding: Onboarding,
      subscriptions: SubscriptionCommands,
      system: System,
      work: Work
    ]
  end
end
