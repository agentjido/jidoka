defmodule JidokaTest.Agents.BuilderWorkspaceAgent do
  @moduledoc false

  alias Jidoka.Agents.Builder.{Tools, Workspace}

  use Jido.Agent,
    name: "builder_workspace_fixture",
    description: "Runs The Builder's file tools without a model.",
    plugins: [Workspace]

  routes do
    signal_source "/fixture/builder-workspace"

    route "fixture.builder.read", Tools.Read do
      state(:unchanged)
      reply("fixture.builder.read.result", from: output())
    end

    route "fixture.builder.write", Tools.Write do
      state(:unchanged)
      reply("fixture.builder.write.result", from: output())
    end

    route "fixture.builder.edit", Tools.Edit do
      state(:unchanged)
      reply("fixture.builder.edit.result", from: output())
    end

    route "fixture.builder.glob", Tools.Glob do
      state(:unchanged)
      reply("fixture.builder.glob.result", from: output())
    end

    route "fixture.builder.grep", Tools.Grep do
      state(:unchanged)
      reply("fixture.builder.grep.result", from: output())
    end

    route "fixture.builder.bash", Tools.Bash do
      state(:unchanged)
      reply("fixture.builder.bash.result", from: output())
    end

    route "fixture.builder.run_check", Tools.RunCheck do
      state(:unchanged)
      reply("fixture.builder.run_check.result", from: output())
    end
  end

  realms do
    realm(:default, profile: :files)
  end
end
