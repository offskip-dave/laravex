defmodule Laravex.Http.Middleware.TrustHosts do
  @moduledoc """
  Reject requests whose Host header is not trusted (Laravel TrustHosts).

  Configure `TRUSTED_HOSTS` (comma-separated) or `config("app.trusted_hosts")`.
  Empty/nil allows all hosts. Patterns may use a leading `*.` subdomain wildcard.
  """

  def handle(request, _opts) do
    case trusted_hosts() do
      [] ->
        {:ok, request}

      hosts ->
        host = request_host(request)

        if host && Enum.any?(hosts, &match_host?(&1, host)) do
          {:ok, request}
        else
          {:halt, Laravex.Http.Response.html("Invalid Host header.", 400)}
        end
    end
  end

  defp trusted_hosts do
    raw =
      Laravex.Config.Repository.get("app.trusted_hosts") ||
        Laravex.Env.get("TRUSTED_HOSTS", nil)

    cond do
      is_nil(raw) or raw == "" or raw == false ->
        []

      is_binary(raw) ->
        String.split(raw, ",", trim: true)

      is_list(raw) ->
        Enum.map(raw, &to_string/1)

      true ->
        []
    end
  end

  defp request_host(request) do
    Process.get(:laravex_client_host) ||
      Laravex.Http.Request.header(request, "x-forwarded-host") ||
      Laravex.Http.Request.header(request, "host")
  end

  defp match_host?(pattern, host) do
    pattern = String.downcase(String.trim(pattern))
    host = String.downcase(String.trim(host)) |> strip_port()

    cond do
      pattern == host ->
        true

      String.starts_with?(pattern, "*.") ->
        suffix = String.trim_leading(pattern, "*.")
        host == suffix or String.ends_with?(host, "." <> suffix)

      true ->
        false
    end
  end

  defp strip_port(host) do
    case String.split(host, ":", parts: 2) do
      [h, _] -> h
      [h] -> h
    end
  end
end

defmodule Laravex.Http.Middleware.SetCacheHeaders do
  @moduledoc """
  Set Cache-Control / ETag on the response (`cache.headers` alias).

      Router.get("/asset", handler, middleware: ["cache.headers:public;max_age=60;etag"])
  """

  def handle(request, opts) do
    Process.put(:laravex_cache_headers, opts)
    {:ok, request}
  end

  def terminate(_request, %Laravex.Http.Response{} = response) do
    case Process.get(:laravex_cache_headers) do
      nil ->
        response

      opts when is_list(opts) ->
        apply_headers(response, opts)

      _ ->
        response
    end
  end

  def parse_arg(nil), do: []
  def parse_arg(""), do: []

  def parse_arg(arg) when is_binary(arg) do
    arg
    |> String.split(";", trim: true)
    |> Enum.reduce([], fn part, acc ->
      part = String.trim(part)

      cond do
        part in ["public", "private", "no_cache", "no_store", "must_revalidate", "etag"] ->
          Keyword.put(acc, String.to_atom(part), true)

        String.contains?(part, "=") ->
          [k, v] = String.split(part, "=", parts: 2)
          key = k |> String.trim() |> String.to_atom()
          val = String.trim(v)

          value =
            case Integer.parse(val) do
              {n, ""} -> n
              _ -> val
            end

          Keyword.put(acc, key, value)

        true ->
          acc
      end
    end)
  end

  defp apply_headers(response, opts) do
    directives =
      []
      |> maybe_dir(opts, :public, "public")
      |> maybe_dir(opts, :private, "private")
      |> maybe_dir(opts, :no_cache, "no-cache")
      |> maybe_dir(opts, :no_store, "no-store")
      |> maybe_dir(opts, :must_revalidate, "must-revalidate")
      |> then(fn d ->
        case Keyword.get(opts, :max_age) do
          n when is_integer(n) -> ["max-age=#{n}" | d]
          _ -> d
        end
      end)
      |> Enum.reverse()

    headers =
      if directives != [] do
        [{"cache-control", Enum.join(directives, ", ")} | response.headers]
      else
        response.headers
      end

    headers =
      if Keyword.get(opts, :etag) do
        body_for_hash =
          case response.body do
            {:stream, path} when is_binary(path) -> File.read!(path)
            bin when is_binary(bin) -> bin
            _ -> ""
          end

        etag = :crypto.hash(:sha256, body_for_hash) |> Base.encode16(case: :lower)
        [{"etag", ~s("#{etag}")} | headers]
      else
        headers
      end

    %{response | headers: headers}
  end

  defp maybe_dir(dirs, opts, key, value) do
    if Keyword.get(opts, key), do: [value | dirs], else: dirs
  end
end

defmodule Laravex.Http.Middleware.TrustProxies do
  @moduledoc """
  Honor `X-Forwarded-*` when the peer is a trusted proxy (Laravel TrustProxies).

  Configure via `TRUSTED_PROXIES` (`*` or comma-separated hosts) or
  `config("app.trusted_proxies")`.
  """

  def handle(request, _opts) do
    request =
      if trusted?(request) do
        ip = first_forwarded(Laravex.Http.Request.header(request, "x-forwarded-for"))
        proto = Laravex.Http.Request.header(request, "x-forwarded-proto")
        host = Laravex.Http.Request.header(request, "x-forwarded-host")

        if ip, do: Process.put(:laravex_client_ip, ip)

        if proto,
          do: Process.put(:laravex_client_secure, String.downcase(to_string(proto)) == "https")

        if host, do: Process.put(:laravex_client_host, host)

        normalize_forwarded_prefix(request)
      else
        request
      end

    {:ok, request}
  end

  # Ignore invalid X-Forwarded-Prefix values from trusted proxies (#62810).
  defp normalize_forwarded_prefix(request) do
    case Laravex.Http.Request.header(request, "x-forwarded-prefix") do
      nil ->
        Process.delete(:laravex_forwarded_prefix)
        request

      raw ->
        prefixes =
          raw
          |> to_string()
          |> String.split(",")
          |> Enum.map(&normalize_prefix_segment/1)

        if Enum.any?(prefixes, &is_nil/1) do
          Process.delete(:laravex_forwarded_prefix)
          headers = Map.delete(request.headers, "x-forwarded-prefix")
          %{request | headers: headers}
        else
          joined = Enum.join(prefixes, ", ")
          first = prefixes |> List.first() |> Kernel.||("") |> String.trim_trailing("/")
          first = if first == "/", do: "", else: first
          Process.put(:laravex_forwarded_prefix, first)
          headers = Map.put(request.headers, "x-forwarded-prefix", joined)
          %{request | headers: headers}
        end
    end
  end

  defp normalize_prefix_segment(prefix) do
    prefix = String.trim(prefix)

    prefix =
      if prefix != "" and not String.starts_with?(prefix, "/") do
        "/" <> prefix
      else
        prefix
      end

    if Regex.match?(~r{^(/[A-Za-z0-9\-._~%!$&*+;=:@]+)*/?$}, prefix) do
      prefix
    else
      nil
    end
  end

  defp trusted?(request) do
    peer = request.peer || Process.get(:laravex_peer)

    case trusted_proxies(peer) do
      [] ->
        false

      list ->
        is_binary(peer) and Enum.any?(list, &match_proxy?(&1, peer))
    end
  end

  defp trusted_proxies(peer) do
    raw = Laravex.Config.Repository.get("app.trusted_proxies")

    raw =
      if is_nil(raw) or raw == "" or raw == false do
        Laravex.Env.get("TRUSTED_PROXIES", nil)
      else
        raw
      end

    cond do
      is_nil(raw) or raw == "" or raw == false ->
        []

      # Wildcard trusts only the calling peer — not 0.0.0.0/0 (#62702).
      raw in ["*", "**", true, "true"] ->
        if is_binary(peer) and peer != "", do: [peer], else: []

      is_binary(raw) ->
        String.split(raw, ",", trim: true)

      is_list(raw) ->
        Enum.map(raw, &to_string/1)

      true ->
        []
    end
  end

  defp match_proxy?(pattern, peer) do
    pattern = String.trim(to_string(pattern))
    peer = String.trim(to_string(peer))

    cond do
      pattern == peer -> true
      String.contains?(pattern, "/") -> in_cidr?(peer, pattern)
      true -> false
    end
  end

  defp in_cidr?(ip, cidr) do
    case String.split(cidr, "/") do
      [base, bits] ->
        with {:ok, ip_t} <- :inet.parse_address(String.to_charlist(ip)),
             {:ok, base_t} <- :inet.parse_address(String.to_charlist(base)),
             {bits_i, ""} <- Integer.parse(bits),
             true <- tuple_size(ip_t) == 4 and tuple_size(base_t) == 4 do
          mask = ipv4_mask(bits_i)
          Bitwise.band(ipv4_int(ip_t), mask) == Bitwise.band(ipv4_int(base_t), mask)
        else
          _ -> false
        end

      _ ->
        false
    end
  rescue
    _ -> false
  end

  defp ipv4_int({a, b, c, d}), do: a * 16_777_216 + b * 65_536 + c * 256 + d

  defp ipv4_mask(0), do: 0

  defp ipv4_mask(bits) when bits in 1..32 do
    Bitwise.bsl(0xFFFFFFFF, 32 - bits) |> Bitwise.band(0xFFFFFFFF)
  end

  defp first_forwarded(nil), do: nil

  defp first_forwarded(value) when is_binary(value) do
    value
    |> String.split(",", parts: 2)
    |> hd()
    |> String.trim()
    |> case do
      "" -> nil
      ip -> ip
    end
  end
end

defmodule Laravex.Http.Middleware.HandleCors do
  @moduledoc "CORS headers + OPTIONS preflight (Laravel HandleCors)."

  def handle(request, _opts) do
    if matches_path?(request.path) do
      if request.method == "OPTIONS" do
        {:halt, cors_response(request, Laravex.Http.Response.new(204, ""))}
      else
        Process.put(:laravex_cors_request, request)
        {:ok, request}
      end
    else
      {:ok, request}
    end
  end

  def terminate(_request, %Laravex.Http.Response{} = response) do
    case Process.get(:laravex_cors_request) do
      %Laravex.Http.Request{} = req -> cors_response(req, response)
      _ -> response
    end
  end

  defp matches_path?(path) do
    paths = Laravex.Config.Repository.get("cors.paths", ["api/*"])

    Enum.any?(List.wrap(paths), fn pattern ->
      Laravex.Http.Request.is?(%Laravex.Http.Request{path: path}, pattern)
    end)
  end

  defp cors_response(request, response) do
    origin = Laravex.Http.Request.header(request, "origin") || "*"
    allowed_origins = List.wrap(Laravex.Config.Repository.get("cors.allowed_origins", ["*"]))
    allow_origin = resolve_origin(origin, allowed_origins)

    methods =
      case Laravex.Config.Repository.get("cors.allowed_methods", ["*"]) do
        ["*"] -> "GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS"
        list -> Enum.join(List.wrap(list), ", ")
      end

    headers =
      case Laravex.Config.Repository.get("cors.allowed_headers", ["*"]) do
        ["*"] ->
          Laravex.Http.Request.header(request, "access-control-request-headers") || "*"

        list ->
          Enum.join(List.wrap(list), ", ")
      end

    exposed =
      Laravex.Config.Repository.get("cors.exposed_headers", [])
      |> List.wrap()
      |> Enum.join(", ")

    max_age = Laravex.Config.Repository.get("cors.max_age", 0)
    credentials? = truthy?(Laravex.Config.Repository.get("cors.supports_credentials", false))

    cors_headers =
      [
        {"access-control-allow-origin", allow_origin},
        {"access-control-allow-methods", methods},
        {"access-control-allow-headers", headers}
      ]
      |> then(fn h ->
        if exposed != "", do: [{"access-control-expose-headers", exposed} | h], else: h
      end)
      |> then(fn h ->
        if max_age && max_age != 0,
          do: [{"access-control-max-age", to_string(max_age)} | h],
          else: h
      end)
      |> then(fn h ->
        if credentials?, do: [{"access-control-allow-credentials", "true"} | h], else: h
      end)

    %{response | headers: cors_headers ++ response.headers}
  end

  defp resolve_origin(_origin, ["*"]), do: "*"

  defp resolve_origin(origin, allowed) when is_binary(origin) do
    if origin in allowed, do: origin, else: List.first(allowed) || "*"
  end

  defp resolve_origin(_, _), do: "*"

  defp truthy?(v), do: v in [true, "true", 1, "1"]
end

defmodule Laravex.Http.Exceptions.PostTooLargeException do
  @moduledoc "Raised when request input keys exceed the cumulative byte limit (Laravel PostTooLargeException)."
  defexception message: "The cumulative size of the input keys is too large.", plug_status: 413
end

defmodule Laravex.Http.Middleware.TransformsRequest do
  @moduledoc false

  # Laravel TransformsRequest::$maxKeyBytes — 20 MiB cumulative key size per request.
  @max_key_bytes 20 * 1024 * 1024

  def clean(map, transform) when is_map(map) and is_function(transform, 2) do
    {cleaned, _} = clean_map(map, "", 0, transform)
    cleaned
  end

  defp clean_map(map, key_prefix, key_bytes, transform) when is_map(map) do
    Enum.reduce(map, {%{}, key_bytes}, fn {k, v}, {acc, bytes} ->
      key = to_string(k)
      bytes = bytes + byte_size(key_prefix) + byte_size(key)

      if bytes > @max_key_bytes do
        raise Laravex.Http.Exceptions.PostTooLargeException
      end

      full_key = key_prefix <> key

      {cleaned, bytes} =
        cond do
          is_map(v) ->
            clean_map(v, full_key <> ".", bytes, transform)

          is_list(v) ->
            clean_list(v, full_key, bytes, transform)

          true ->
            {transform.(full_key, v), bytes}
        end

      {Map.put(acc, k, cleaned), bytes}
    end)
  end

  defp clean_list(list, key_prefix, key_bytes, transform) do
    {items, bytes} =
      Enum.with_index(list)
      |> Enum.reduce({[], key_bytes}, fn {item, idx}, {acc, bytes} ->
        idx_s = Integer.to_string(idx)
        bytes = bytes + byte_size(key_prefix) + 1 + byte_size(idx_s)

        if bytes > @max_key_bytes do
          raise Laravex.Http.Exceptions.PostTooLargeException
        end

        full_key = "#{key_prefix}.#{idx_s}"

        {cleaned, bytes} =
          cond do
            is_map(item) -> clean_map(item, full_key <> ".", bytes, transform)
            is_list(item) -> clean_list(item, full_key, bytes, transform)
            true -> {transform.(full_key, item), bytes}
          end

        {[cleaned | acc], bytes}
      end)

    {Enum.reverse(items), bytes}
  end
end

defmodule Laravex.Http.Middleware.TrimStrings do
  @moduledoc "Trim string request input (except password fields)."

  @except ~w(password password_confirmation current_password)

  def handle(request, opts) do
    except = Keyword.get(opts, :except, @except) |> Enum.map(&to_string/1)

    params =
      Laravex.Http.Middleware.TransformsRequest.clean(request.params, fn key, value ->
        leaf = key |> String.split(".") |> List.last()

        cond do
          leaf in except -> value
          is_binary(value) -> String.trim(value)
          true -> value
        end
      end)

    {:ok, %{request | params: params}}
  end
end

defmodule Laravex.Http.Middleware.ConvertEmptyStringsToNull do
  @moduledoc "Convert empty string request input to nil."

  def handle(request, _opts) do
    params =
      Laravex.Http.Middleware.TransformsRequest.clean(request.params, fn _key, value ->
        if value == "", do: nil, else: value
      end)

    {:ok, %{request | params: params}}
  end
end
