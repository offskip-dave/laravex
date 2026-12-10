defmodule Laravex.Reverb.Server do
  @moduledoc "Accept TCP connections; route WebSocket upgrades and HTTP API."

  use GenServer

  alias Laravex.Broadcasting.PusherAuth
  alias Laravex.Reverb.{Connection, HttpApi, Websocket}

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(opts) do
    cfg = PusherAuth.reverb_config()
    host = Keyword.get(opts, :host, cfg.host) |> to_charlist()
    port = Keyword.get(opts, :port, cfg.port)

    {:ok, listen} =
      :gen_tcp.listen(port, [
        :binary,
        active: false,
        packet: :raw,
        reuseaddr: true,
        ip: parse_ip(host)
      ])

    {:ok, actual} = :inet.port(listen)
    spawn_link(fn -> accept_loop(listen) end)
    {:ok, %{listen: listen, port: actual}}
  end

  def port do
    case Process.whereis(__MODULE__) do
      nil -> nil
      pid -> GenServer.call(pid, :port)
    end
  end

  @impl true
  def handle_call(:port, _from, state), do: {:reply, state.port, state}

  defp accept_loop(listen) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        spawn(fn -> handle_client(socket) end)
        accept_loop(listen)

      {:error, :closed} ->
        :ok

      {:error, _} ->
        accept_loop(listen)
    end
  end

  defp handle_client(socket) do
    case :gen_tcp.recv(socket, 0, 10_000) do
      {:ok, data} ->
        case parse_http(data) do
          {:ws, path, headers, _rest} ->
            cfg = PusherAuth.reverb_config()

            if String.starts_with?(path, "/app/#{cfg.key}") or String.starts_with?(path, "/app/") do
              case Websocket.accept(socket, headers) do
                :ok ->
                  :inet.setopts(socket, active: :once)
                  Connection.start(socket)

                _ ->
                  :gen_tcp.close(socket)
              end
            else
              send_http(socket, 404, "Not Found")
              :gen_tcp.close(socket)
            end

          {:http, method, path, headers, body, query} ->
            {status, resp_body} = HttpApi.handle(method, path, query, body)
            send_http(socket, status, resp_body, headers_out(headers))
            :gen_tcp.close(socket)

          :error ->
            :gen_tcp.close(socket)
        end

      _ ->
        :gen_tcp.close(socket)
    end
  end

  defp parse_http(data) do
    case String.split(data, "\r\n\r\n", parts: 2) do
      [head, body] ->
        [request_line | header_lines] = String.split(head, "\r\n")

        case String.split(request_line, " ") do
          [method, path_qs | _] ->
            {path, query} = split_path(path_qs)

            headers =
              Enum.reduce(header_lines, %{}, fn line, acc ->
                case String.split(line, ":", parts: 2) do
                  [k, v] -> Map.put(acc, String.downcase(String.trim(k)), String.trim(v))
                  _ -> acc
                end
              end)

            upgrade = String.downcase(Map.get(headers, "upgrade", ""))

            if upgrade == "websocket" do
              {:ws, path, headers, body}
            else
              content_length =
                case Integer.parse(Map.get(headers, "content-length", "0")) do
                  {n, _} -> n
                  _ -> 0
                end

              body =
                if byte_size(body) < content_length do
                  # Incomplete body — for unit simplicity use what we have
                  body
                else
                  binary_part(body, 0, min(byte_size(body), content_length))
                end

              {:http, method, path, headers, body, query}
            end

          _ ->
            :error
        end

      _ ->
        :error
    end
  end

  defp split_path(path_qs) do
    case String.split(path_qs, "?", parts: 2) do
      [path] ->
        {path, %{}}

      [path, qs] ->
        query =
          qs
          |> URI.decode_query()
          |> Map.new(fn {k, v} -> {k, v} end)

        {path, query}
    end
  end

  defp send_http(socket, status, body, extra \\ []) do
    reason = status_reason(status)

    headers =
      [
        "HTTP/1.1 #{status} #{reason}",
        "content-type: application/json",
        "content-length: #{byte_size(body)}",
        "connection: close"
      ] ++ extra

    :gen_tcp.send(socket, Enum.join(headers, "\r\n") <> "\r\n\r\n" <> body)
  end

  defp headers_out(_), do: []

  defp status_reason(200), do: "OK"
  defp status_reason(401), do: "Unauthorized"
  defp status_reason(404), do: "Not Found"
  defp status_reason(400), do: "Bad Request"
  defp status_reason(_), do: "Error"

  defp parse_ip(host) when is_list(host) do
    case :inet.parse_address(host) do
      {:ok, ip} -> ip
      _ -> {0, 0, 0, 0}
    end
  end

  defp parse_ip(host) when is_binary(host), do: parse_ip(String.to_charlist(host))
  defp parse_ip(_), do: {0, 0, 0, 0}
end
