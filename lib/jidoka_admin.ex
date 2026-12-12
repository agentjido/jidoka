defmodule JidokaAdmin do
  use Boundary,
    top_level?: true,
    deps: [Jidoka, JidokaLink],
    check: [in: true, out: true, aliases: true],
    exports: [
      Routes,
      Auth,
      AdminLive,
      ContextLive,
      CapabilityLive,
      DiagnosticsLive,
      DiagnosticDownload
    ]

  @moduledoc "Local development views for inspecting and operating Jidoka."
end
