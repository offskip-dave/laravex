defmodule Laravex.Mcp.Server do
  @moduledoc """
  Line-delimited JSON-RPC MCP subset over stdio for Cursor agents.

  Start with `./artisan mcp:serve` or `mix laravex.mcp`.
  """

  alias Laravex.Mcp.Tools
  alias Laravex.Support.JSON

  def serve do
    IO.write(:stderr, "Laravex MCP server listening on stdio\n")
    loop()
  end

  defp loop do
    case IO.read(:stdio, :line) do
      :eof ->
        :ok

      {:error, _} ->
        :ok

      line when is_binary(line) ->
        line = String.trim(line)

        if line != "" do
          handle_line(line)
        end

        loop()
    end
  end

  def handle_line(line) when is_binary(line) do
    case JSON.decode(line) do
      {:ok, msg} when is_map(msg) ->
        reply = dispatch(msg)
        if reply, do: write(reply)
        :ok

      _ ->
        write(%{
          "jsonrpc" => "2.0",
          "id" => nil,
          "error" => %{"code" => -32700, "message" => "Parse error"}
        })
    end
  end

  def dispatch(%{"method" => "notifications/initialized"}), do: nil
  def dispatch(%{"method" => "initialized"}), do: nil

  def dispatch(%{"method" => "initialize", "id" => id}) do
    %{
      "jsonrpc" => "2.0",
      "id" => id,
      "result" => %{
        "protocolVersion" => "2024-11-05",
        "capabilities" => %{"tools" => %{}},
        "serverInfo" => %{"name" => "laravex", "version" => "0.1.0"}
      }
    }
  end

  def dispatch(%{"method" => "tools/list", "id" => id}) do
    %{
      "jsonrpc" => "2.0",
      "id" => id,
      "result" => %{"tools" => Tools.definitions()}
    }
  end

  def dispatch(%{"method" => "tools/call", "id" => id, "params" => params}) do
    name = Map.get(params, "name") || Map.get(params, :name)
    arguments = Map.get(params, "arguments") || Map.get(params, :arguments) || %{}

    case Tools.call(name, arguments) do
      {:ok, result} ->
        %{
          "jsonrpc" => "2.0",
          "id" => id,
          "result" => %{
            "content" => [
              %{"type" => "text", "text" => JSON.encode!(result)}
            ]
          }
        }

      {:error, message} ->
        %{
          "jsonrpc" => "2.0",
          "id" => id,
          "result" => %{
            "content" => [%{"type" => "text", "text" => message}],
            "isError" => true
          }
        }
    end
  end

  def dispatch(%{"method" => "ping", "id" => id}) do
    %{"jsonrpc" => "2.0", "id" => id, "result" => %{}}
  end

  def dispatch(%{"id" => id, "method" => method}) do
    %{
      "jsonrpc" => "2.0",
      "id" => id,
      "error" => %{"code" => -32601, "message" => "Method not found: #{method}"}
    }
  end

  def dispatch(%{"method" => _}), do: nil

  def dispatch(_) do
    %{
      "jsonrpc" => "2.0",
      "id" => nil,
      "error" => %{"code" => -32600, "message" => "Invalid Request"}
    }
  end

  defp write(msg) when is_map(msg) do
    IO.write(:stdio, JSON.encode!(msg) <> "\n")
  end
end
