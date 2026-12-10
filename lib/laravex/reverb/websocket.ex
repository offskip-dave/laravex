defmodule Laravex.Reverb.Websocket do
  @moduledoc "RFC6455 WebSocket framing (server side, zero-Hex)."

  import Bitwise

  @doc "Perform HTTP upgrade handshake; returns :ok after sending 101 response."
  def accept(socket, headers) when is_map(headers) do
    key = Map.get(headers, "sec-websocket-key") || Map.get(headers, "Sec-WebSocket-Key")

    if is_nil(key) or key == "" do
      {:error, :missing_key}
    else
      accept = accept_key(key)

      resp =
        "HTTP/1.1 101 Switching Protocols\r\n" <>
          "Upgrade: websocket\r\n" <>
          "Connection: Upgrade\r\n" <>
          "Sec-WebSocket-Accept: #{accept}\r\n" <>
          "\r\n"

      case :gen_tcp.send(socket, resp) do
        :ok -> :ok
        err -> err
      end
    end
  end

  def accept_key(client_key) do
    :crypto.hash(:sha, client_key <> "258EAFA5-E914-47DA-95CA-C5AB0DC85B11")
    |> Base.encode64()
  end

  @doc "Encode a text frame (server → client, unmasked)."
  def encode_text(payload) when is_binary(payload) do
    encode_frame(0x1, payload)
  end

  def encode_close(code \\ 1000, reason \\ "") do
    body = <<code::16>> <> reason
    encode_frame(0x8, body)
  end

  def encode_pong(payload \\ "") do
    encode_frame(0xA, payload)
  end

  defp encode_frame(opcode, payload) do
    len = byte_size(payload)

    header =
      cond do
        len < 126 -> <<0b1000::4, opcode::4, 0::1, len::7>>
        len < 65536 -> <<0b1000::4, opcode::4, 0::1, 126::7, len::16>>
        true -> <<0b1000::4, opcode::4, 0::1, 127::7, len::64>>
      end

    header <> payload
  end

  @doc "Decode one or more frames from a binary buffer. Returns {frames, rest}."
  def decode(buffer) when is_binary(buffer) do
    do_decode(buffer, [])
  end

  defp do_decode(buffer, acc) when byte_size(buffer) < 2, do: {Enum.reverse(acc), buffer}

  defp do_decode(<<fin::1, _rsv::3, opcode::4, masked::1, len7::7, rest::binary>> = full, acc) do
    case read_length(len7, rest) do
      :incomplete ->
        {Enum.reverse(acc), full}

      {len, rest2} when is_integer(len) ->
        mask_bytes = if masked == 1, do: 4, else: 0
        need = mask_bytes + len

        if byte_size(rest2) < need do
          {Enum.reverse(acc), full}
        else
          {mask, after_mask} =
            if masked == 1 do
              <<m::binary-size(4), r::binary>> = rest2
              {m, r}
            else
              {"", rest2}
            end

          <<payload::binary-size(^len), leftover::binary>> = after_mask
          payload = if masked == 1, do: unmask(payload, mask), else: payload

          frame = %{
            fin: fin == 1,
            opcode: opcode,
            payload: payload,
            close?: opcode == 0x8,
            ping?: opcode == 0x9,
            pong?: opcode == 0xA,
            text?: opcode == 0x1,
            binary?: opcode == 0x2
          }

          do_decode(leftover, [frame | acc])
        end
    end
  end

  defp do_decode(buffer, acc), do: {Enum.reverse(acc), buffer}

  defp read_length(126, rest) when byte_size(rest) >= 2 do
    <<l::16, r::binary>> = rest
    {l, r}
  end

  defp read_length(127, rest) when byte_size(rest) >= 8 do
    <<l::64, r::binary>> = rest
    {l, r}
  end

  defp read_length(n, rest) when n < 126, do: {n, rest}
  defp read_length(_, _), do: :incomplete

  defp unmask(payload, <<m0, m1, m2, m3>>) do
    mask = {m0, m1, m2, m3}

    payload
    |> :binary.bin_to_list()
    |> Enum.with_index()
    |> Enum.map(fn {b, i} -> bxor(b, elem(mask, rem(i, 4))) end)
    |> :binary.list_to_bin()
  end
end
