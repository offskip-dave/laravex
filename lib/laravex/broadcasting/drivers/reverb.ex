defmodule Laravex.Broadcasting.Drivers.Reverb do
  @moduledoc "Publish events to the local Reverb Hub (or HTTP to a remote Reverb host)."
  @behaviour Laravex.Broadcasting.Driver

  alias Laravex.Broadcasting.PusherAuth
  alias Laravex.Support.JSON

  @impl true
  def broadcast(%{channel: channel, event: event, data: data} = _message) do
    if Process.whereis(Laravex.Reverb.Hub) do
      Laravex.Reverb.Hub.publish(to_string(channel), to_string(event), data)
      :ok
    else
      publish_http(channel, event, data)
    end
  end

  def broadcast(message) when is_map(message) do
    broadcast(%{
      channel: Map.get(message, :channel) || Map.get(message, "channel"),
      event: Map.get(message, :event) || Map.get(message, "event"),
      data: Map.get(message, :data) || Map.get(message, "data") || %{}
    })
  end

  defp publish_http(channel, event, data) do
    cfg = PusherAuth.reverb_config()
    path = "/apps/#{cfg.app_id}/events"
    body = JSON.encode!(%{name: event, channels: [channel], data: data_as_string(data)})
    params = PusherAuth.sign_request("POST", path, %{}, body, cfg.key, cfg.secret)
    qs = URI.encode_query(params)
    scheme = if cfg.scheme == "https", do: "https", else: "http"
    host = if cfg.host in ["0.0.0.0", ""], do: "127.0.0.1", else: cfg.host
    url = "#{scheme}://#{host}:#{cfg.port}#{path}?#{qs}"

    request = {
      String.to_charlist(url),
      [{~c"content-type", ~c"application/json"}],
      ~c"application/json",
      body
    }

    _ = :httpc.request(:post, request, [], [])
    :ok
  rescue
    _ -> :ok
  end

  defp data_as_string(data) when is_binary(data), do: data
  defp data_as_string(data), do: JSON.encode!(data)
end
