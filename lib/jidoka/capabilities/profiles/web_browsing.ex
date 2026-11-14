defmodule Jidoka.Capabilities.Profiles.WebBrowsing do
  @moduledoc "The complete interactive web browsing profile for an AI Agent."

  @behaviour Jidoka.Capabilities.Profile

  @impl true
  def id, do: "profiles/web-browsing"

  @impl true
  def vsn, do: 1

  @impl true
  def name, do: "Web browsing"

  @impl true
  def description do
    "Add the web-browsing Skill, core Browser Actions, and Browser Plugin."
  end

  @impl true
  def capabilities do
    ["skills/web-browsing" | browser_capabilities()]
  end

  defp browser_capabilities do
    [Jido.Browser.Plugin | Jido.Browser.Plugin.actions()]
    |> Enum.map(&reference/1)
  end

  defp reference(module) do
    %{id: id, vsn: vsn} =
      Enum.find(List.wrap(module.__jido_catalog_manifest__()), &(&1.target == module))

    %{"id" => id, "vsn" => vsn}
  end
end
