defmodule Mix.Tasks.Laravex.Mcp do
  @moduledoc "Start the Laravex MCP stdio server (`mix laravex.mcp`)."
  use Mix.Task

  @shortdoc "Start Laravex MCP server on stdio"

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.start")
    _ = Laravex.Foundation.Server.boot!()
    Laravex.Mcp.Server.serve()
  end
end
