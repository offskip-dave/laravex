defmodule Laravex.Tests.Unit.Mcp.McpToolsTest do
  use ExUnit.Case, async: false

  alias Laravex.Mcp.Server
  alias Laravex.Mcp.Tools
  alias Laravex.Support.JSON

  test "allowlist accepts route:list and make:model" do
    assert Tools.allowed?("route:list")
    assert Tools.allowed?("make:model")
    assert Tools.allowed?("install:inertia")
    assert Tools.allowed?("list")
    refute Tools.allowed?("tinker")
    refute Tools.allowed?("queue:work")
  end

  test "destructive commands require confirm" do
    assert Tools.destructive?("db:wipe")
    assert {:error, msg} = Tools.call("artisan", %{"args" => ["db:wipe"]})
    assert String.contains?(msg, "confirm")
  end

  test "tools/list JSON-RPC returns definitions" do
    reply =
      Server.dispatch(%{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "tools/list"
      })

    assert reply["id"] == 1
    names = Enum.map(reply["result"]["tools"], & &1["name"])
    assert "artisan" in names
    assert "routes" in names
    assert "project_info" in names
  end

  test "initialize handshake" do
    reply =
      Server.dispatch(%{
        "jsonrpc" => "2.0",
        "id" => 0,
        "method" => "initialize",
        "params" => %{}
      })

    assert reply["result"]["serverInfo"]["name"] == "laravex"
  end

  test "handle_line parse error returns invalid json response shape via dispatch" do
    reply = Server.dispatch(%{"foo" => "bar"})
    assert reply["error"]["code"] == -32600
  end

  test "project_info tool" do
    assert {:ok, info} = Tools.call("project_info", %{})
    assert is_binary(info["base_path"])
    assert is_boolean(info["inertia_installed"])
    assert String.contains?(info["laravel_sync_tip"], "FRAMEWORK")
  end

  test "env_check does not leak secrets" do
    assert {:ok, check} = Tools.call("env_check", %{})
    assert Map.has_key?(check, "app_key_present")
    refute Map.has_key?(check, "app_key")
  end

  test "tools/call artisan list via JSON-RPC" do
    reply =
      Server.dispatch(%{
        "jsonrpc" => "2.0",
        "id" => 3,
        "method" => "tools/call",
        "params" => %{"name" => "artisan", "arguments" => %{"args" => ["list"]}}
      })

    assert reply["id"] == 3
    [content] = reply["result"]["content"]
    {:ok, decoded} = JSON.decode(content["text"])
    assert decoded["exit_code"] == 0
    assert is_binary(decoded["output"])
  end
end
