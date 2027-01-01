defmodule JidokaLink.Operations.System do
  @moduledoc false

  alias Jido.Joi
  alias JidokaLink.Operation

  @page_size 10

  @inventory Operation.published(__ENV__, :inventory,
               id: "system.inventory",
               kind: "query",
               version: 1,
               description: "List saved Agent definitions, registered Actions or Realms.",
               target: :principal,
               facade: {:inventory, ["section", "offset"]},
               schema:
                 Joi.object(
                   %{
                     "section" => Joi.enum(["agents", "actions", "realms"]) |> Joi.required(),
                     "offset" => Joi.integer() |> Joi.min(0) |> Joi.required()
                   },
                   unrecognized_keys: :error
                 )
             )

  @doc "Returns the registered system operations."
  def operations do
    [
      local: [
        health: 0,
        upgrade_status: 0,
        set_automatic_upgrade_checks: 1,
        check_for_upgrade: 0,
        subscribe_to_upgrades: 0
      ],
      published: [@inventory]
    ]
  end

  @doc "Dispatches an in-process system operation."
  def local(:health), do: Jidoka.system_health()
  def local(:upgrade_status), do: Jidoka.upgrade_status()

  def local({:set_automatic_upgrade_checks, enabled}) when is_boolean(enabled),
    do: Jidoka.set_automatic_upgrade_checks(enabled)

  def local(:check_for_upgrade), do: Jidoka.check_for_upgrade()
  def local(:subscribe_to_upgrades), do: Jidoka.subscribe_to_upgrades()

  @doc "Dispatches a published system operation."
  def run(:inventory, %{"section" => "actions", "offset" => offset}, _context) do
    Jidoka.actions()
    |> Enum.map(&Map.take(&1, ["id", "vsn", "label"]))
    |> page(offset)
  end

  def run(:inventory, %{"section" => "agents", "offset" => offset}, _context) do
    case Jidoka.list_agent_definitions() do
      {:ok, agents} ->
        agents
        |> Enum.sort_by(& &1.id)
        |> Enum.map(fn agent ->
          %{
            "id" => agent.id,
            "name" => agent.document["name"],
            "definition_version" => agent.definition_version
          }
        end)
        |> page(offset)

      {:error, _reason} ->
        {:error, %{"code" => "inventory_unavailable"}}
    end
  end

  def run(:inventory, %{"section" => "realms", "offset" => offset}, _context) do
    case Jidoka.list_realms() do
      {:ok, realms} ->
        realms
        |> Enum.map(&%{"id" => &1.id, "profile_id" => &1.profile_id, "archived" => &1.archived})
        |> page(offset)

      {:error, _reason} ->
        {:error, %{"code" => "inventory_unavailable"}}
    end
  end

  defp page(entries, offset) do
    {items, rest} = entries |> Enum.slice(offset, @page_size + 1) |> Enum.split(@page_size)
    next_offset = if rest != [], do: offset + @page_size
    {:ok, %{"items" => items, "next_offset" => next_offset}}
  end
end
