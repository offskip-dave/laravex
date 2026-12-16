defmodule Laravex.TestCase do
  @moduledoc "Port of tests/TestCase.php — feature HTTP helpers + assertions."

  use ExUnit.CaseTemplate

  using do
    quote do
      import Laravex.TestCase
      import ExUnit.Assertions
    end
  end

  setup do
    Process.delete(:laravex_acting_as)
    Process.delete(:laravex_request)
    Process.delete(:laravex_without_middleware)
    _ = Laravex.Foundation.Server.boot!()
    :ok
  end

  # --- actingAs -------------------------------------------------------------

  def acting_as(user) do
    Process.put(:laravex_acting_as, user)
    user
  end

  def without_acting_as do
    Process.delete(:laravex_acting_as)
    :ok
  end

  @doc "Omit route middleware by alias or module name for subsequent HTTP calls in this process."
  def without_middleware(names) when is_list(names) do
    Process.put(:laravex_without_middleware, Enum.map(names, &to_string/1))
    :ok
  end

  @doc "Fake Vite tags and fonts for the current process (#62760)."
  def without_vite do
    Laravex.Vite.without()
  end

  def with_vite do
    Laravex.Vite.with_vite()
  end

  # --- HTTP verbs -----------------------------------------------------------

  def get(path, headers \\ %{}), do: call("GET", path, %{}, headers)

  def post(path, body \\ %{}, headers \\ %{}) do
    call("POST", path, body, headers)
  end

  def put(path, body \\ %{}, headers \\ %{}) do
    call("PUT", path, body, headers)
  end

  def patch(path, body \\ %{}, headers \\ %{}) do
    call("PATCH", path, body, headers)
  end

  def delete(path, body \\ %{}, headers \\ %{}) do
    call("DELETE", path, body, headers)
  end

  def json(method, path, body \\ %{}, headers \\ %{}) do
    headers =
      headers
      |> Map.new(fn {k, v} -> {to_string(k), to_string(v)} end)
      |> Map.put_new("accept", "application/json")
      |> Map.put_new("content-type", "application/json")

    call(String.upcase(to_string(method)), path, body, headers)
  end

  defp call(method, path, body, headers) do
    headers = Map.new(headers || %{}, fn {k, v} -> {to_string(k), to_string(v)} end)
    {raw_body, headers} = encode_body(body, headers)

    request = Laravex.Http.Request.capture(method, path, headers, raw_body)
    Laravex.Foundation.Application.handle_request(request)
  end

  defp encode_body(body, headers) when is_map(body) or is_list(body) do
    ct = Map.get(headers, "content-type", "")

    cond do
      String.contains?(ct, "application/json") or headers["accept"] == "application/json" ->
        {Laravex.Support.JSON.encode!(body),
         Map.put_new(headers, "content-type", "application/json")}

      true ->
        {URI.encode_query(Map.new(body, fn {k, v} -> {to_string(k), to_string(v)} end)),
         Map.put_new(headers, "content-type", "application/x-www-form-urlencoded")}
    end
  end

  defp encode_body(body, headers) when is_binary(body), do: {body, headers}
  defp encode_body(_, headers), do: {"", headers}

  # --- assertions -----------------------------------------------------------

  def assert_status(%Laravex.Http.Response{status: status} = resp, expected) do
    if status == expected do
      assert true
    else
      flunk(status_failure_message(resp, expected, status))
    end
  end

  defp status_failure_message(resp, expected, status) do
    base = "Expected response status code [#{expected}] but received #{status}"

    if json_response?(resp) do
      case Laravex.Support.JSON.decode(resp.body || "") do
        {:ok, %{"errors" => errors}} ->
          base <> "\nJSON errors: " <> inspect(errors)

        _ ->
          base
      end
    else
      base
    end
  end

  def assert_ok(%Laravex.Http.Response{} = resp), do: assert_status(resp, 200)
  def assert_created(%Laravex.Http.Response{} = resp), do: assert_status(resp, 201)
  def assert_no_content(%Laravex.Http.Response{} = resp), do: assert_status(resp, 204)

  def assert_see(%Laravex.Http.Response{body: body}, text) do
    assert String.contains?(body, text)
  end

  def assert_dont_see(%Laravex.Http.Response{body: body}, text) do
    refute String.contains?(body, text)
  end

  def assert_redirected(%Laravex.Http.Response{} = resp, to \\ nil) do
    assert resp.status in [301, 302, 303, 307, 308]

    location =
      Enum.find_value(resp.headers, fn
        {"location", v} -> v
        {"Location", v} -> v
        _ -> nil
      end)

    assert is_binary(location)

    if to do
      assert location == to or String.ends_with?(location, to)
    end

    resp
  end

  @doc "Assert a validation response is valid, ignoring Content-Type parameters (#62789)."
  def assert_valid(%Laravex.Http.Response{} = resp) do
    if json_response?(resp) do
      assert resp.status in 200..299
    else
      assert resp.status in [200, 201, 204, 302, 303]
    end

    resp
  end

  def assert_invalid(%Laravex.Http.Response{} = resp, keys \\ nil) do
    if json_response?(resp) do
      assert resp.status == 422
    else
      assert resp.status in [302, 303, 422]
    end

    if keys do
      body = resp.body || ""

      Enum.each(List.wrap(keys), fn key ->
        assert String.contains?(body, to_string(key))
      end)
    end

    resp
  end

  defp json_response?(%Laravex.Http.Response{} = resp) do
    ct =
      resp.headers
      |> Enum.find_value("", fn {k, v} ->
        if String.downcase(to_string(k)) == "content-type", do: to_string(v)
      end)
      |> String.downcase()
      |> String.split(";", parts: 2)
      |> hd()
      |> String.trim()

    ct == "application/json" or String.ends_with?(ct, "+json")
  end

  def assert_json(%Laravex.Http.Response{body: body}, expected \\ nil) do
    decoded =
      case Laravex.Support.JSON.decode(body) do
        {:ok, data} -> data
        _ -> flunk("Response body is not valid JSON: #{inspect(body)}")
      end

    if expected do
      assert_json_subset(decoded, expected)
    end

    decoded
  end

  defp assert_json_subset(actual, expected) when is_map(expected) and is_map(actual) do
    Enum.each(expected, fn {k, v} ->
      key = to_string(k)

      assert Map.has_key?(actual, key) or Map.has_key?(actual, k),
             "Missing JSON key #{inspect(key)}"

      actual_v = Map.get(actual, key) || Map.get(actual, k)
      assert_json_subset(actual_v, v)
    end)
  end

  defp assert_json_subset(actual, expected), do: assert(actual == expected)

  def session(key, default \\ nil) do
    case Process.get(:laravex_request) do
      %{session: session} when is_map(session) -> Map.get(session, to_string(key), default)
      _ -> default
    end
  end

  def assert_database_has(table, attrs) when is_binary(table) and is_map(attrs) do
    attrs = Laravex.Database.Model.stringify(attrs)

    query =
      Enum.reduce(attrs, Laravex.Database.Query.table(table), fn {column, value}, q ->
        Laravex.Database.Query.where(q, column, value)
      end)

    case Laravex.Database.Query.first(query) do
      nil ->
        flunk("Failed asserting that table #{inspect(table)} has #{inspect(attrs)}")

      _row ->
        :ok
    end
  end

  def assert_session_has(key, value \\ :__present__) do
    actual = session(key, :__missing__)
    assert actual != :__missing__, "Session missing key #{inspect(key)}"

    if value != :__present__ do
      assert actual == value
    end
  end
end
