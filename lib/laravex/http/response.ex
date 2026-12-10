defmodule Laravex.Http.Response do
  @moduledoc false

  defstruct status: 200, body: "", headers: [], cookies: []

  def new(status, body, headers \\ []) do
    %__MODULE__{status: status, body: normalize_body(body), headers: headers}
  end

  def html(body, status \\ 200) do
    new(status, body, [{"content-type", "text/html; charset=utf-8"}])
  end

  def json(data, status \\ 200) do
    new(status, Laravex.Support.JSON.encode!(stringify(data)), [
      {"content-type", "application/json; charset=utf-8"}
    ])
  end

  @doc """
  Laravel LengthAwarePaginator-shaped JSON envelope.
  `mapper` transforms each item in `page.data`.
  """
  def json_paginated(page, mapper \\ & &1, status \\ 200) when is_map(page) do
    data = Map.get(page, :data) || Map.get(page, "data") || []
    total = Map.get(page, :total) || Map.get(page, "total") || 0
    per_page = Map.get(page, :per_page) || Map.get(page, "per_page") || 15
    current = Laravex.Http.Paginator.current_page(page)
    last = Laravex.Http.Paginator.last_page(page)
    path = Laravex.Http.Paginator.pager_path(page)

    json(
      %{
        data: Enum.map(List.wrap(data), mapper),
        links: %{
          first: Laravex.Http.Paginator.page_url(page, 1, path),
          last: Laravex.Http.Paginator.page_url(page, last, path),
          prev:
            if(current > 1,
              do: Laravex.Http.Paginator.page_url(page, current - 1, path),
              else: nil
            ),
          next:
            if(current < last,
              do: Laravex.Http.Paginator.page_url(page, current + 1, path),
              else: nil
            )
        },
        meta: %{
          current_page: current,
          from: if(total == 0, do: nil, else: (current - 1) * per_page + 1),
          last_page: last,
          path: path,
          per_page: per_page,
          to: min(current * per_page, total),
          total: total
        }
      },
      status
    )
  end

  def redirect(to, status \\ 302) do
    new(status, "", [{"location", to}])
  end

  @doc """
  Keep a redirect on the current origin and rebuild the target from parsed
  components, dropping userinfo (#62802).
  """
  def enforce_same_origin(%__MODULE__{} = response, fallback, opts \\ []) do
    location =
      response.headers
      |> Enum.find_value(fn
        {k, v} -> if String.downcase(to_string(k)) == "location", do: v
      end)

    request = Process.get(:laravex_request)
    rebuilt = rebuild_same_origin(location, request, fallback, opts)

    headers =
      Enum.map(response.headers, fn {k, v} ->
        if String.downcase(to_string(k)) == "location", do: {k, rebuilt}, else: {k, v}
      end)

    %{response | headers: headers}
  end

  def location(%__MODULE__{headers: headers}) do
    Enum.find_value(headers, fn {k, v} ->
      if String.downcase(to_string(k)) == "location", do: v
    end)
  end

  defp rebuild_same_origin(target, request, fallback, opts) do
    validate_scheme = Keyword.get(opts, :validate_scheme, true)
    validate_port = Keyword.get(opts, :validate_port, true)

    with true <- is_binary(target),
         %URI{host: host} = parsed when is_binary(host) and host != "" <- URI.parse(target),
         current <- current_origin(request, parsed),
         true <- is_binary(current.host) do
      target_host = String.downcase(host)
      current_host = String.downcase(current.host)

      scheme_ok = not validate_scheme or parsed.scheme == current.scheme
      port_ok = not validate_port or effective_port(parsed) == effective_port(current)

      if target_host != current_host or not scheme_ok or not port_ok do
        fallback
      else
        rebuilt = %{parsed | userinfo: nil, host: current_host, authority: nil}
        URI.to_string(rebuilt)
      end
    else
      _ -> fallback
    end
  end

  defp current_origin(nil, _target) do
    url = Laravex.Config.Repository.get("app.url") || "http://localhost"
    URI.parse(to_string(url))
  end

  defp current_origin(request, target) do
    scheme =
      case Process.get(:laravex_client_secure) do
        true -> "https"
        false -> "http"
        _ -> target.scheme || "http"
      end

    host =
      Process.get(:laravex_client_host) ||
        Laravex.Http.Request.header(request, "host") ||
        "localhost"

    host_s = to_string(host)

    {hostname, port} =
      case String.split(host_s, ":", parts: 2) do
        [h, p] ->
          case Integer.parse(p) do
            {n, ""} -> {h, n}
            _ -> {host_s, nil}
          end

        [h] ->
          {h, nil}
      end

    %URI{scheme: scheme, host: hostname, port: port}
  end

  defp effective_port(%URI{port: port, scheme: scheme}) do
    port || if(scheme == "https", do: 443, else: 80)
  end

  def no_content, do: new(204, "")

  def created(data \\ nil) do
    case data do
      nil -> new(201, "")
      %{} = map -> json(map, 201)
      other -> new(201, to_string(other), [{"content-type", "text/plain; charset=utf-8"}])
    end
  end

  @doc """
  File download response.

      Laravex.Http.Response.download(contents, "export.csv")
      Laravex.Http.Response.download(contents, "photo.png", content_type: "image/png", inline: true)
  """
  def download(contents, filename, opts \\ []) when is_binary(filename) do
    content_type = Keyword.get(opts, :content_type, "application/octet-stream")
    disposition = if Keyword.get(opts, :inline, false), do: "inline", else: "attachment"
    safe_name = String.replace(filename, "\"", "")

    new(200, contents, [
      {"content-type", content_type},
      {"content-disposition", ~s(#{disposition}; filename="#{safe_name}")}
    ])
  end

  @doc "File download response with a streamed on-disk body (`{:stream, path}`)."
  def stream_download(full_path, filename, opts \\ [])
      when is_binary(full_path) and is_binary(filename) do
    content_type = Keyword.get(opts, :content_type, "application/octet-stream")
    disposition = if Keyword.get(opts, :inline, false), do: "inline", else: "attachment"
    safe_name = String.replace(filename, "\"", "")

    new(200, {:stream, full_path}, [
      {"content-type", content_type},
      {"content-disposition", ~s(#{disposition}; filename="#{safe_name}")}
    ])
  end

  def file(path, opts \\ []) when is_binary(path) do
    filename = Keyword.get(opts, :as) || Path.basename(path)
    contents = File.read!(path)
    download(contents, filename, opts)
  end

  def with_status(%__MODULE__{} = resp, status) when is_integer(status) do
    %{resp | status: status}
  end

  def with_header(%__MODULE__{} = resp, name, value) do
    key = String.downcase(to_string(name))
    headers = Enum.reject(resp.headers, fn {k, _} -> String.downcase(to_string(k)) == key end)
    %{resp | headers: headers ++ [{key, to_string(value)}]}
  end

  def with_headers(%__MODULE__{} = resp, headers) when is_map(headers) do
    Enum.reduce(headers, resp, fn {k, v}, acc -> with_header(acc, k, v) end)
  end

  def with_headers(%__MODULE__{} = resp, headers) when is_list(headers) do
    Enum.reduce(headers, resp, fn
      {k, v}, acc -> with_header(acc, k, v)
      _, acc -> acc
    end)
  end

  def with_cookie(%__MODULE__{} = resp, name, value, opts \\ []) do
    max_age = Keyword.get(opts, :max_age)
    path = Keyword.get(opts, :path, Laravex.Config.Repository.get("session.path", "/"))
    http_only = Keyword.get(opts, :http_only, true)
    domain = Keyword.get(opts, :domain, Laravex.Config.Repository.get("session.domain"))

    secure =
      Keyword.get(opts, :secure, truthy?(Laravex.Config.Repository.get("session.secure", false)))

    same_site =
      Keyword.get(opts, :same_site, Laravex.Config.Repository.get("session.same_site", "lax"))

    cookie =
      "#{name}=#{URI.encode(to_string(value))}; Path=#{path}" <>
        if(http_only, do: "; HttpOnly", else: "") <>
        if(max_age, do: "; Max-Age=#{max_age}", else: "") <>
        if(domain not in [nil, "", "null"], do: "; Domain=#{domain}", else: "") <>
        if(secure, do: "; Secure", else: "") <>
        if(same_site not in [nil, ""], do: "; SameSite=#{same_site_token(same_site)}", else: "")

    %{resp | cookies: resp.cookies ++ [cookie]}
  end

  defp same_site_token(v) when is_atom(v), do: same_site_token(Atom.to_string(v))
  defp same_site_token(v) when is_binary(v), do: String.capitalize(String.downcase(v))
  defp same_site_token(_), do: "Lax"

  defp truthy?(v), do: v in [true, "true", 1, "1"]

  def to_iodata(%__MODULE__{} = response) do
    reason = reason_phrase(response.status)
    body_bin = body_binary(response.body)

    set_cookies = Enum.map(response.cookies, fn c -> {"set-cookie", c} end)

    headers =
      (response.headers ++
         set_cookies ++ [{"content-length", Integer.to_string(byte_size(body_bin))}])
      |> Enum.map(fn {k, v} -> "#{k}: #{v}\r\n" end)

    [
      "HTTP/1.1 #{response.status} #{reason}\r\n",
      headers,
      "connection: close\r\n",
      "\r\n",
      body_bin
    ]
  end

  defp normalize_body({:stream, _} = stream), do: stream
  defp normalize_body(body), do: to_string(body)

  defp body_binary({:stream, path}) when is_binary(path), do: File.read!(path)
  defp body_binary(body) when is_binary(body), do: body
  defp body_binary(other), do: to_string(other)

  defp stringify(map) when is_map(map) do
    Map.new(map, fn {k, v} -> {to_string(k), v} end)
  end

  defp stringify(other), do: %{"data" => inspect(other)}

  defp reason_phrase(200), do: "OK"
  defp reason_phrase(201), do: "Created"
  defp reason_phrase(204), do: "No Content"
  defp reason_phrase(302), do: "Found"
  defp reason_phrase(400), do: "Bad Request"
  defp reason_phrase(401), do: "Unauthorized"
  defp reason_phrase(403), do: "Forbidden"
  defp reason_phrase(404), do: "Not Found"
  defp reason_phrase(419), do: "Page Expired"
  defp reason_phrase(422), do: "Unprocessable Entity"
  defp reason_phrase(429), do: "Too Many Requests"
  defp reason_phrase(500), do: "Internal Server Error"
  defp reason_phrase(_), do: "OK"
end
