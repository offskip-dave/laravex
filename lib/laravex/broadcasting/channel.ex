defmodule Laravex.Broadcasting.Channel do
  @moduledoc """
  Broadcast channel authorization registry (Laravel `routes/channels.php` lite).

      Laravex.Broadcasting.Channel.channel("orders.{id}", fn user, %{"id" => id} ->
        to_string(user.id) == to_string(id)
      end)

      Laravex.Broadcasting.Channel.authorize("orders.42", user)
  """

  @table :laravex_broadcast_channels

  def ensure do
    if :ets.whereis(@table) == :undefined do
      try do
        _ = :ets.new(@table, [:named_table, :public, :ordered_set])
        :ok
      rescue
        ArgumentError -> :ok
      end
    else
      :ok
    end
  end

  def reset do
    if :ets.whereis(@table) != :undefined, do: :ets.delete(@table)
    ensure()
  end

  @doc """
  Register a channel pattern. Callback receives `(user, params_map)` and should
  return truthy to authorize.
  """
  def channel(pattern, callback)
      when (is_binary(pattern) or is_atom(pattern)) and is_function(callback, 2) do
    ensure()
    :ets.insert(@table, {to_string(pattern), callback})
    :ok
  end

  @doc """
  Authorize a channel. Returns `false`, `true`, or a presence map
  `%{id: user_id, info: %{...}}` / `%{"id" => ..., "info" => ...}`.
  """
  def authorize(channel_name, user) when is_binary(channel_name) do
    ensure()

    result =
      @table
      |> :ets.tab2list()
      |> Enum.find_value(fn {pattern, callback} ->
        case match_pattern(pattern, channel_name) do
          {:ok, params} ->
            try do
              case callback.(user, params) do
                false -> :deny
                nil -> :deny
                true -> {:allow, true}
                map when is_map(map) -> {:allow, map}
                _ -> {:allow, true}
              end
            rescue
              _ -> :deny
            end

          :nomatch ->
            nil
        end
      end)

    case result do
      {:allow, value} -> value
      :deny -> false
      nil -> false
    end
  end

  @doc "Build Echo auth JSON for private/presence channels."
  def auth_response(socket_id, channel_name, user) do
    cfg = Laravex.Broadcasting.PusherAuth.reverb_config()

    case authorize(channel_name, user) do
      false ->
        {:error, :forbidden}

      true ->
        auth =
          Laravex.Broadcasting.PusherAuth.socket_auth(
            cfg.key,
            cfg.secret,
            socket_id,
            channel_name
          )

        {:ok, %{"auth" => auth}}

      map when is_map(map) ->
        user_id = Map.get(map, :id) || Map.get(map, "id")
        info = Map.get(map, :info) || Map.get(map, "info") || %{}

        channel_data =
          Laravex.Support.JSON.encode!(%{
            "user_id" => to_string(user_id),
            "user_info" => info
          })

        auth =
          Laravex.Broadcasting.PusherAuth.socket_auth(
            cfg.key,
            cfg.secret,
            socket_id,
            channel_name,
            channel_data
          )

        {:ok, %{"auth" => auth, "channel_data" => channel_data}}
    end
  end

  def all do
    ensure()
    :ets.tab2list(@table) |> Enum.map(fn {pattern, _} -> pattern end)
  end

  defp match_pattern(pattern, name) do
    pattern_parts = String.split(pattern, ".")
    name_parts = String.split(name, ".")

    if length(pattern_parts) != length(name_parts) do
      :nomatch
    else
      Enum.zip(pattern_parts, name_parts)
      |> Enum.reduce_while(%{}, fn {pat, val}, params ->
        cond do
          String.starts_with?(pat, "{") and String.ends_with?(pat, "}") ->
            key =
              pat
              |> String.trim_leading("{")
              |> String.trim_trailing("}")

            {:cont, Map.put(params, key, val)}

          pat == val ->
            {:cont, params}

          true ->
            {:halt, :nomatch}
        end
      end)
      |> case do
        :nomatch -> :nomatch
        params when is_map(params) -> {:ok, params}
      end
    end
  end
end
