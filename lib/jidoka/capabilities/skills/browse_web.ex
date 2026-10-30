defmodule Jidoka.Capabilities.Skills.BrowseWeb do
  @moduledoc "The standard interactive web browsing capability for an AI Agent."

  @behaviour Jidoka.Capabilities.Skill

  @impl true
  def id, do: "skills/web-browsing"

  @impl true
  def vsn, do: 1

  @impl true
  def name, do: "Web browsing"

  @impl true
  def description,
    do: "Navigate, inspect, read, and interact with web pages through Jido Browser."

  @impl true
  def capabilities do
    [Jido.Browser.Plugin | Jido.Browser.Plugin.actions()]
    |> Enum.map(&reference/1)
  end

  defp reference(module) do
    %{id: id, vsn: vsn} = module.__jido_authoring__()
    %{"id" => id, "vsn" => vsn}
  end
end
