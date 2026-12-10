defmodule Laravex.Broadcasting.Drivers.Pusher do
  @moduledoc "Remote Pusher Channels SaaS adapter (signed HTTP trigger API)."
  @behaviour Laravex.Broadcasting.Driver

  alias Laravex.Broadcasting.PusherAuth
  alias Laravex.Support.JSON

  @impl true
  def broadcast(%{channel: channel, event: event, data: data}) do
    cfg = PusherAuth.config()
    path = "/apps/#{cfg.app_id}/events"

    body =
      JSON.encode!(%{name: event, channels: [to_string(channel)], data: data_as_string(data)})

    params = PusherAuth.sign_request("POST", path, %{}, body, cfg.key, cfg.secret)
    qs = URI.encode_query(params)
    host = cfg.host || "api-#{cfg.cluster}.pusher.com"
    scheme = if cfg.use_tls, do: "https", else: "http"
    url = "#{scheme}://#{host}#{path}?#{qs}"

    request = {
      String.to_charlist(url),
      [{~c"content-type", ~c"application/json"}],
      ~c"application/json",
      body
    }

    case :httpc.request(:post, request, [{:timeout, 5_000}], []) do
      {:ok, {{_, code, _}, _, _}} when code in 200..299 -> :ok
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  rescue
    e -> {:error, e}
  end

  def broadcast(message) when is_map(message) do
    broadcast(%{
      channel: Map.get(message, :channel) || Map.get(message, "channel"),
      event: Map.get(message, :event) || Map.get(message, "event"),
      data: Map.get(message, :data) || Map.get(message, "data") || %{}
    })
  end

  @doc "Expose last signed request shape for tests (via Process dictionary)."
  def capture_request(fun) when is_function(fun, 0) do
    Process.put(:laravex_pusher_capture, true)
    fun.()
  after
    Process.delete(:laravex_pusher_capture)
  end

  defp data_as_string(data) when is_binary(data), do: data
  defp data_as_string(data), do: JSON.encode!(data)
end
