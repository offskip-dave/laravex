defmodule Laravex.Broadcasting.PusherAuth do
  @moduledoc """
  Shared Pusher Channels signing (HMAC-SHA256) for Reverb HTTP API and cloud Pusher driver.
  """

  @doc "Socket auth string `key:signature` for private/presence channels."
  def socket_auth(key, secret, socket_id, channel_name, channel_data \\ nil)
      when is_binary(key) and is_binary(secret) do
    string_to_sign =
      if is_binary(channel_data) and channel_data != "" do
        "#{socket_id}:#{channel_name}:#{channel_data}"
      else
        "#{socket_id}:#{channel_name}"
      end

    sig = hmac_hex(secret, string_to_sign)
    "#{key}:#{sig}"
  end

  @doc """
  Sign a Pusher REST request.

  Returns query params map including `auth_signature`.
  """
  def sign_request(method, path, params, body, key, secret)
      when is_binary(method) and is_binary(path) and is_map(params) do
    auth_key = key
    auth_timestamp = Map.get(params, "auth_timestamp") || to_string(System.system_time(:second))
    auth_version = Map.get(params, "auth_version") || "1.0"

    base =
      params
      |> Map.drop(["auth_signature"])
      |> Map.merge(%{
        "auth_key" => auth_key,
        "auth_timestamp" => auth_timestamp,
        "auth_version" => auth_version
      })

    body_md5 =
      if is_binary(body) and body != "" do
        :crypto.hash(:md5, body) |> Base.encode16(case: :lower)
      else
        nil
      end

    base =
      if body_md5, do: Map.put(base, "body_md5", body_md5), else: base

    query =
      base
      |> Enum.sort_by(fn {k, _} -> k end)
      |> Enum.map(fn {k, v} -> "#{k}=#{v}" end)
      |> Enum.join("&")

    string_to_sign = "#{String.upcase(method)}\n#{path}\n#{query}"
    signature = hmac_hex(secret, string_to_sign)

    Map.put(base, "auth_signature", signature)
  end

  def verify_request(method, path, params, body, key, secret) do
    provided = Map.get(params, "auth_signature") || Map.get(params, :auth_signature)
    expected = sign_request(method, path, Map.delete(params, "auth_signature"), body, key, secret)
    provided == expected["auth_signature"]
  end

  def hmac_hex(secret, data) do
    :crypto.mac(:hmac, :sha256, secret, data) |> Base.encode16(case: :lower)
  end

  def config do
    conn = Laravex.Config.Repository.get("broadcasting.connections.pusher") || %{}
    reverb = Laravex.Config.Repository.get("broadcasting.connections.reverb") || %{}

    %{
      app_id:
        to_string(
          System.get_env("PUSHER_APP_ID") || System.get_env("REVERB_APP_ID") ||
            Map.get(conn, "app_id") || Map.get(reverb, "app_id") || "laravex"
        ),
      key:
        to_string(
          System.get_env("PUSHER_APP_KEY") || System.get_env("REVERB_APP_KEY") ||
            Map.get(conn, "key") || Map.get(reverb, "key") || "laravex-key"
        ),
      secret:
        to_string(
          System.get_env("PUSHER_APP_SECRET") || System.get_env("REVERB_APP_SECRET") ||
            Map.get(conn, "secret") || Map.get(reverb, "secret") || "laravex-secret"
        ),
      cluster:
        to_string(
          System.get_env("PUSHER_APP_CLUSTER") ||
            Map.get(conn, "options") |> get_in_opt("cluster") ||
            "mt1"
        ),
      host: Map.get(conn, "options") |> get_in_opt("host"),
      use_tls: truthy?(Map.get(conn, "options") |> get_in_opt("useTLS") || true)
    }
  end

  def reverb_config do
    reverb = Laravex.Config.Repository.get("broadcasting.connections.reverb") || %{}
    opts = Map.get(reverb, "options") || %{}

    %{
      app_id:
        to_string(System.get_env("REVERB_APP_ID") || Map.get(reverb, "app_id") || "laravex"),
      key: to_string(System.get_env("REVERB_APP_KEY") || Map.get(reverb, "key") || "laravex-key"),
      secret:
        to_string(
          System.get_env("REVERB_APP_SECRET") || Map.get(reverb, "secret") || "laravex-secret"
        ),
      host: System.get_env("REVERB_HOST") || Map.get(opts, "host") || "0.0.0.0",
      port: parse_int(System.get_env("REVERB_PORT") || Map.get(opts, "port") || 8080),
      scheme: System.get_env("REVERB_SCHEME") || Map.get(opts, "scheme") || "http",
      scaling?:
        truthy?(
          System.get_env("REVERB_SCALING_ENABLED") ||
            Laravex.Config.Repository.get("reverb.scaling.enabled") ||
            false
        )
    }
  end

  defp get_in_opt(nil, _), do: nil

  defp get_in_opt(map, key) when is_map(map),
    do: Map.get(map, key) || Map.get(map, to_string(key))

  defp get_in_opt(_, _), do: nil

  defp parse_int(v) when is_integer(v), do: v

  defp parse_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, _} -> n
      _ -> 8080
    end
  end

  defp parse_int(_), do: 8080

  defp truthy?(v) when v in [true, 1, "1", "true", "TRUE", "on", "yes"], do: true
  defp truthy?(_), do: false
end
