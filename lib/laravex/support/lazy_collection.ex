defmodule Laravex.Support.LazyCollection do
  @moduledoc """
  Lazy enumerable wrapper (Laravel LazyCollection lite).

      LazyCollection.make(1..1_000_000) |> LazyCollection.map(&(&1 * 2)) |> Enum.take(3)
  """

  defstruct stream: nil

  def make(enumerable) when is_map(enumerable) and not is_struct(enumerable) do
    %__MODULE__{stream: Stream.map(enumerable, fn {k, v} -> {k, v} end)}
  end

  def make(enumerable) when is_list(enumerable) or is_struct(enumerable) do
    %__MODULE__{stream: Stream.map(enumerable, & &1)}
  end

  def make(fun) when is_function(fun, 0) do
    %__MODULE__{stream: Stream.resource(fun, fn _ -> {:halt, nil} end, fn _ -> :ok end)}
  end

  def map(%__MODULE__{stream: stream}, fun) when is_function(fun, 1) do
    %__MODULE__{stream: Stream.map(stream, fun)}
  end

  def filter(%__MODULE__{stream: stream}, fun) when is_function(fun, 1) do
    %__MODULE__{stream: Stream.filter(stream, fun)}
  end

  def reject(%__MODULE__{stream: stream}, fun) when is_function(fun, 1) do
    %__MODULE__{stream: Stream.reject(stream, fun)}
  end

  def take(%__MODULE__{stream: stream}, n) when is_integer(n) do
    %__MODULE__{stream: Stream.take(stream, n)}
  end

  def each(%__MODULE__{stream: stream}, fun) when is_function(fun, 1) do
    Stream.each(stream, fun) |> Stream.run()
    :ok
  end

  def to_list(%__MODULE__{stream: stream}), do: Enum.to_list(stream)

  def first(%__MODULE__{stream: stream}, default \\ nil) do
    case Enum.take(stream, 1) do
      [v] -> v
      _ -> default
    end
  end

  def count(%__MODULE__{stream: stream}), do: Enum.count(stream)

  @doc "Return the only item. Duplicate keys still count as multiple items (#62731)."
  def sole(%__MODULE__{} = lazy) do
    items = keyed_items(lazy)

    case items do
      [{_k, only}] -> only
      [only] -> only
      [] -> raise ArgumentError, "Collection is empty (expected exactly one item)."
      _ -> raise ArgumentError, "Collection has more than one item."
    end
  end

  @doc "Keep selected keys, preserving original keys (#62730)."
  def select(%__MODULE__{} = lazy, keys) when is_list(keys) do
    wanted = MapSet.new(Enum.map(keys, &to_string/1))

    selected =
      lazy
      |> keyed_items()
      |> Enum.filter(fn
        {k, _v} -> MapSet.member?(wanted, to_string(k))
        _ -> false
      end)

    %__MODULE__{stream: Stream.map(selected, & &1)}
  end

  defp keyed_items(%__MODULE__{stream: stream}) do
    stream
    |> Enum.to_list()
    |> Enum.with_index()
    |> Enum.map(fn
      {{k, v}, _i} -> {k, v}
      {item, i} -> {i, item}
    end)
  end

  defimpl Enumerable do
    def count(%{stream: stream}), do: Enumerable.count(stream)
    def member?(%{stream: stream}, value), do: Enumerable.member?(stream, value)
    def reduce(%{stream: stream}, acc, fun), do: Enumerable.reduce(stream, acc, fun)
    def slice(%{stream: stream}), do: Enumerable.slice(stream)
  end
end
