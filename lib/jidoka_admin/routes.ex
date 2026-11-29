defmodule JidokaAdmin.Routes do
  @moduledoc false

  defmacro admin_routes do
    quote do
      import JidoStudio.Router, only: [jido_studio: 2]

      scope "/admin", alias: false do
        pipe_through :browser

        post "/diagnostics/download", JidokaAdmin.DiagnosticDownload, :download

        live_session :jidoka_admin do
          live "/", JidokaAdmin.AdminLive, :index
          live "/operator", JidokaAdmin.AdminLive, :operator
          live "/capabilities", JidokaAdmin.CapabilityLive, :capabilities
          live "/traces", JidokaAdmin.DiagnosticsLive, :traces
          live "/failures", JidokaAdmin.DiagnosticsLive, :failures
          live "/find", JidokaAdmin.DiagnosticsLive, :find
          live "/access", JidokaAdmin.DiagnosticsLive, :access
          live "/diagnostics", JidokaAdmin.DiagnosticsLive, :diagnostics
          live "/accounts", JidokaAdmin.ContextLive, :accounts
          live "/agents", JidokaAdmin.ContextLive, :agents
          live "/chat", JidokaAdmin.ContextLive, :chat
          live "/inference", JidokaAdmin.ContextLive, :inference
          live "/realm", JidokaAdmin.ContextLive, :realm
          live "/runtime", JidokaAdmin.ContextLive, :runtime
          live "/settings", JidokaAdmin.ContextLive, :settings
          live "/storage", JidokaAdmin.ContextLive, :storage
          live "/system", JidokaAdmin.ContextLive, :system
        end

        jido_studio("/studio", jido: unquote(Jidoka.Jido))
      end
    end
  end
end
