defmodule Laravex.Reverb.HttpApi do
  @moduledoc "Pusher-compatible HTTP API served by Reverb."

  alias Laravex.Broadcasting.PusherAuth
  alias Laravex.Reverb.Hub
  alias Laravex.Support.JSON

  def handle(method, path, query, body) do
    cfg = PusherAuth.reverb_config()
    params = stringify_query(query)

    cond do
      not String.contains?(path, "/apps/#{cfg.app_id}") and
          not match_app_path?(path, cfg.app_id) ->
        {404, JSON.encode!(%{"error" => "Unknown app"})}

      method in ["POST", "post"] and String.ends_with?(path, "/events") ->
        if PusherAuth.verify_request("POST", path, params, body, cfg.key, cfg.secret) do
          trigger_events(body)
        else
          {401, JSON.encode!(%{"error" => "Invalid signature"})}
        end

      method in ["POST", "post"] and String.ends_with?(path, "/batch_events") ->
        if PusherAuth.verify_request("POST", path, params, body, cfg.key, cfg.secret) do
          trigger_batch(body)
        else
          {401, JSON.encode!(%{"error" => "Invalid signature"})}
        end

      method in ["GET", "get"] and String.ends_with?(path, "/connections") ->
        {200, JSON.encode!(%{"connections" => Hub.connections_count()})}

      method in ["GET", "get"] and String.ends_with?(path, "/channels") ->
        channels = Hub.channels() |> Enum.map(fn ch -> {ch, %{}} end) |> Map.new()
        {200, JSON.encode!(%{"channels" => channels})}

      true ->
        {404, JSON.encode!(%{"error" => "Not found"})}
    end
  end

  defp match_app_path?(path, app_id) do
    String.contains?(path, "/apps/#{app_id}/")
  end

  defp trigger_events(body) do
    case JSON.decode(body) do
      {:ok, map} ->
        name = Map.get(map, "name") || Map.get(map, :name)
        data = Map.get(map, "data") || Map.get(map, :data) || %{}
        channels = List.wrap(Map.get(map, "channels") || Map.get(map, "channel") || [])

        Enum.each(channels, fn ch ->
          Hub.publish(to_string(ch), to_string(name), data)
        end)

        {200, "{}"}

      _ ->
        {400, JSON.encode!(%{"error" => "Invalid JSON"})}
    end
  end

  defp trigger_batch(body) do
    case JSON.decode(body) do
      {:ok, %{"batch" => batch}} when is_list(batch) ->
        Enum.each(batch, fn item ->
          name = Map.get(item, "name")
          data = Map.get(item, "data")
          channels = List.wrap(Map.get(item, "channels") || Map.get(item, "channel"))

          Enum.each(channels, fn ch ->
            Hub.publish(to_string(ch), to_string(name), data)
          end)
        end)

        {200, "{}"}

      {:ok, map} when is_map(map) ->
        trigger_events(body)

      _ ->
        {400, JSON.encode!(%{"error" => "Invalid JSON"})}
    end
  end

  defp stringify_query(query) when is_map(query) do
    Map.new(query, fn {k, v} -> {to_string(k), to_string(v)} end)
  end

  defp stringify_query(_), do: %{}
end
