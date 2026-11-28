defmodule JidokaWeb.ChatPreviewLive.Fixtures do
  @moduledoc false

  @doc "Provides example members for the chat preview."
  def members do
    [
      %{kind: :agent, name: "Jido", role: "Lead Agent", present?: true},
      %{kind: :agent, name: "Scout", role: "Analysis Agent", present?: true},
      %{kind: :agent, name: "Relay", role: "Operations Agent", present?: true},
      %{kind: :human, name: "You", role: "Owner", present?: true},
      %{kind: :human, name: "Maya Chen", role: "Operator", present?: true},
      %{kind: :human, name: "Devon Lee", role: "Engineer"}
    ]
  end

  @doc "Provides example analysis text for the chat preview."
  def analysis do
    ~S"""
    ## Schema replay plan

    The sender is **compatible** after normalization. Supply the `sender_id`
    and move the version to the envelope.

    ### What changed

    - Keep the original event identifier.
    - Add a default sender for archived messages.
    - Validate the result against schema v2.

    ### Suggested Elixir

    ```elixir
    def normalize(%{"version" => 1} = signal) do
      signal
      |> Map.put("version", 2)
      |> Map.put_new("sender_id", "legacy")
    end
    ```

    ### Replay result

    | Input | Result |
    | --- | --- |
    | Current events | 12 valid |
    | Archived v1 event | Needs normalization |
    """
  end

  @doc "Provides example sources for the chat preview."
  def sources do
    [
      %{
        title: "MDEx rendering reference",
        label: "hexdocs.pm",
        kind: "Web",
        href: "https://hexdocs.pm/mdex/MDEx.html"
      },
      %{
        title: "Ingress event sample",
        label: "schema-diff.md",
        kind: "File",
        href: "#preview-file"
      },
      %{
        title: "Relay retry trace",
        label: "retry-trace.log",
        kind: "Log",
        href: "#preview-workspace"
      }
    ]
  end
end
