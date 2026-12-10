defmodule Tests.Unit.Process.ProcessInheritStdioTest do
  use ExUnit.Case, async: false

  alias Laravex.Process, as: Proc

  test "inherit_stdio marks the pending process" do
    pending = Proc.command(["true"]) |> Proc.inherit_stdio()
    assert pending.inherit_stdio
  end

  test "inherit_stdio runs a command" do
    result = Proc.command(["true"]) |> Proc.inherit_stdio() |> Proc.run()
    assert result.successful?
    assert result.output == ""
  end
end
