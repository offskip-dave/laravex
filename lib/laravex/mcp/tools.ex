defmodule Laravex.Mcp.Tools do
  @moduledoc "MCP tool definitions and handlers for Laravex ops."

  @destructive ~w(db:wipe migrate:fresh migrate:refresh)

  @allow_prefixes ~w(list about route:list migrate migrate:status migrate:rollback migrate:fresh migrate:refresh db:wipe db:seed db:show make: install: env key:generate optimize optimize:clear config:cache config:clear route:cache route:clear view:clear cache:clear storage:link)

  def definitions do
    [
      %{
        "name" => "artisan",
        "description" =>
          "Run an allowlisted ./artisan command. Pass args as a list (e.g. [\"route:list\"]). Destructive wipe/fresh need confirm=true.",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{
            "args" => %{"type" => "array", "items" => %{"type" => "string"}},
            "confirm" => %{
              "type" => "boolean",
              "description" => "Required for destructive commands"
            }
          },
          "required" => ["args"]
        }
      },
      %{
        "name" => "routes",
        "description" => "List registered HTTP routes (method, URI, name).",
        "inputSchema" => %{"type" => "object", "properties" => %{}}
      },
      %{
        "name" => "config_get",
        "description" =>
          "Read a config value via Laravex.Config.Repository.get/2 (no secrets expanded).",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{
            "key" => %{"type" => "string"},
            "default" => %{}
          },
          "required" => ["key"]
        }
      },
      %{
        "name" => "env_check",
        "description" =>
          "Check presence of APP_KEY and DB connection settings without returning secret values.",
        "inputSchema" => %{"type" => "object", "properties" => %{}}
      },
      %{
        "name" => "project_info",
        "description" => "Base path, whether Inertia is installed, and a short Laravel-sync tip.",
        "inputSchema" => %{"type" => "object", "properties" => %{}}
      }
    ]
  end

  def call("artisan", args) do
    cmd_args = List.wrap(Map.get(args, "args") || Map.get(args, :args) || [])
    confirm = Map.get(args, "confirm") || Map.get(args, :confirm) || false

    case cmd_args do
      [] ->
        {:error, "args required (e.g. [\"list\"])"}

      [command | _] ->
        cond do
          not allowed?(command) ->
            {:error, "Command \"#{command}\" is not allowlisted for MCP."}

          command in @destructive and confirm != true ->
            {:error, "Destructive command \"#{command}\" requires confirm=true."}

          true ->
            {output, code} = capture_artisan(cmd_args)

            {:ok,
             %{
               "exit_code" => code,
               "output" => output,
               "command" => Enum.join(cmd_args, " ")
             }}
        end
    end
  end

  def call("routes", _args) do
    routes =
      Laravex.Routing.Router.routes()
      |> Enum.map(fn r ->
        %{
          "method" => to_string(r.method),
          "uri" => to_string(r.uri),
          "name" => to_string(r.name || "")
        }
      end)

    {:ok, %{"routes" => routes, "count" => length(routes)}}
  end

  def call("config_get", args) do
    key = Map.get(args, "key") || Map.get(args, :key)

    if is_nil(key) or key == "" do
      {:error, "key required"}
    else
      default = Map.get(args, "default", Map.get(args, :default))
      value = Laravex.Config.Repository.get(to_string(key), default)
      {:ok, %{"key" => to_string(key), "value" => redact(to_string(key), value)}}
    end
  end

  def call("env_check", _args) do
    key = Laravex.Env.get("APP_KEY") || Laravex.Config.Repository.get("app.key")
    db = Laravex.Env.get("DB_CONNECTION") || Laravex.Config.Repository.get("database.default")

    {:ok,
     %{
       "app_key_present" => present?(key),
       "db_connection_set" => present?(db),
       "db_connection" => if(present?(db), do: to_string(db), else: nil),
       "app_env" =>
         Laravex.Env.get("APP_ENV") || Laravex.Config.Repository.get("app.env", "local")
     }}
  end

  def call("project_info", _args) do
    base = Laravex.Foundation.Application.base_path()

    {:ok,
     %{
       "base_path" => base,
       "inertia_installed" => Laravex.Inertia.installed?(base),
       "laravel_sync_tip" =>
         "Tracks Laravel 13.x selectively — see docs/FRAMEWORK.md and AGENTS.md. Frontend primary path: ./artisan install:inertia."
     }}
  end

  def call(name, _), do: {:error, "Unknown tool: #{name}"}

  def allowed?(command) when is_binary(command) do
    Enum.any?(@allow_prefixes, fn prefix ->
      command == prefix or String.starts_with?(command, prefix)
    end)
  end

  def allowed?(_), do: false

  def destructive?(command), do: command in @destructive

  defp capture_artisan([command | rest] = _args) do
    commands = Laravex.Console.Kernel.commands()
    previous_gl = Process.group_leader()
    {:ok, string_io} = StringIO.open("")

    try do
      Process.group_leader(self(), string_io)

      case Map.get(commands, command) do
        {fun, _} ->
          fun.(rest)
          {_in, out} = StringIO.contents(string_io)
          {out, 0}

        nil ->
          {_in, out} = StringIO.contents(string_io)
          {out <> "Command \"#{command}\" is not defined.\n", 1}
      end
    rescue
      e ->
        {_in, out} = StringIO.contents(string_io)
        {out <> Exception.message(e), 1}
    catch
      :exit, reason ->
        {_in, out} = StringIO.contents(string_io)
        {out <> inspect(reason), 1}
    after
      Process.group_leader(self(), previous_gl)
      StringIO.close(string_io)
    end
  end

  defp present?(nil), do: false
  defp present?(""), do: false
  defp present?(_), do: true

  defp redact(key, value) do
    lowered = String.downcase(key)

    if String.contains?(lowered, "key") or String.contains?(lowered, "secret") or
         String.contains?(lowered, "password") or String.contains?(lowered, "token") do
      if present?(value), do: "[set]", else: nil
    else
      value
    end
  end
end
