defmodule Laravex.Support.Arr do
  @moduledoc "Laravel Arr helper subset."

  def get(map, key, default \\ nil) when is_map(map) do
    parts = key |> to_string() |> String.split(".")

    Enum.reduce_while(parts, map, fn part, acc ->
      part = decode_path_segment(part)

      cond do
        is_map(acc) and Map.has_key?(acc, part) ->
          {:cont, Map.get(acc, part)}

        is_map(acc) and Map.has_key?(acc, String.to_atom(part)) ->
          {:cont, Map.get(acc, String.to_atom(part))}

        is_list(acc) ->
          case Integer.parse(part) do
            {idx, ""} when idx >= 0 and idx < length(acc) ->
              {:cont, Enum.at(acc, idx)}

            _ ->
              {:halt, default}
          end

        true ->
          {:halt, default}
      end
    end)
  end

  def set(map, key, value) when is_map(map) do
    parts = key |> to_string() |> String.split(".")
    put_nested(map, parts, value)
  end

  def pull(map, key, default \\ nil) when is_map(map) do
    value = get(map, key, default)
    {value, forget(map, key)}
  end

  def forget(map, key) when is_map(map) do
    parts = key |> to_string() |> String.split(".")
    delete_nested(map, parts)
  end

  @doc false
  def encode_path_segment(key) when is_binary(key) do
    if String.contains?(key, ".") or String.contains?(key, "*") or key == "" do
      "__k" <> Base.encode16(key, case: :lower) <> "__"
    else
      key
    end
  end

  def encode_path_segment(key), do: encode_path_segment(to_string(key))

  @doc false
  def decode_path_segment("__k" <> rest) do
    case Regex.run(~r/^([0-9a-f]+)__$/i, rest) do
      [_, hex] ->
        case Base.decode16(hex, case: :mixed) do
          {:ok, key} -> key
          :error -> "__k" <> rest
        end

      _ ->
        "__k" <> rest
    end
  end

  def decode_path_segment(segment), do: segment

  def dot(map, prepend \\ "") when is_map(map) do
    Enum.reduce(map, %{}, fn {k, v}, acc ->
      key = if prepend == "", do: to_string(k), else: prepend <> "." <> to_string(k)

      cond do
        is_map(v) and map_size(v) > 0 ->
          Map.merge(acc, dot(v, key))

        true ->
          Map.put(acc, key, v)
      end
    end)
  end

  def collapse(list) when is_list(list) do
    Enum.flat_map(list, fn
      l when is_list(l) -> l
      other -> [other]
    end)
  end

  def where(list, fun) when is_list(list) and is_function(fun, 1) do
    Enum.filter(list, fun)
  end

  def where(list, key, value) when is_list(list) do
    Enum.filter(list, fn
      map when is_map(map) -> get(map, key) == value
      _ -> false
    end)
  end

  def only(map, keys) when is_map(map) and is_list(keys) do
    key_set = MapSet.new(Enum.map(keys, &to_string/1))

    map
    |> Enum.filter(fn {k, _} -> MapSet.member?(key_set, to_string(k)) end)
    |> Map.new()
  end

  def except(map, keys) when is_map(map) and is_list(keys) do
    key_set = MapSet.new(Enum.map(keys, &to_string/1))

    map
    |> Enum.reject(fn {k, _} -> MapSet.member?(key_set, to_string(k)) end)
    |> Map.new()
  end

  def has?(map, key) when is_map(map) do
    get(map, key, :__missing__) != :__missing__
  end

  @doc "True if any of the keys exist (Laravel `Arr::hasAny`)."
  def has_any?(map, keys) when is_map(map) and is_list(keys) do
    Enum.any?(keys, &has?(map, &1))
  end

  @doc "True if all of the keys exist (Laravel `Arr::has` with multiple keys)."
  def has_all?(map, keys) when is_map(map) and is_list(keys) do
    Enum.all?(keys, &has?(map, &1))
  end

  @doc "Add key/value only if the key is missing."
  def add(map, key, value) when is_map(map) do
    if has?(map, key), do: map, else: set(map, key, value)
  end

  def prepend(list, value) when is_list(list), do: [value | list]

  def prepend(map, key, value) when is_map(map) do
    existing = get(map, key, [])
    existing = if is_list(existing), do: existing, else: [existing]
    set(map, key, [value | existing])
  end

  @doc "Expand dotted keys into a nested map (inverse of `dot/1`)."
  def undot(map) when is_map(map) do
    Enum.reduce(map, %{}, fn {k, v}, acc ->
      set(acc, to_string(k), v)
    end)
  end

  def first(list) when is_list(list), do: List.first(list)

  def first(list, fun) when is_list(list) and is_function(fun, 1), do: first(list, fun, nil)

  def first(list, fun, default) when is_list(list) and is_function(fun, 1) do
    Enum.find(list, default, fun)
  end

  def last(list) when is_list(list), do: List.last(list)

  def last(list, fun) when is_list(list) and is_function(fun, 1), do: last(list, fun, nil)

  def last(list, fun, default) when is_list(list) and is_function(fun, 1) do
    list |> Enum.reverse() |> Enum.find(default, fun)
  end

  def wrap(nil), do: []
  def wrap(list) when is_list(list), do: list
  def wrap(other), do: [other]

  def flatten(list) when is_list(list), do: List.flatten(list)

  def map(list, fun) when is_list(list) and is_function(fun, 1), do: Enum.map(list, fun)

  def map(map, fun) when is_map(map) and is_function(fun, 1) do
    Map.new(map, fn {k, v} ->
      case fun.({k, v}) do
        {nk, nv} -> {nk, nv}
        other -> {k, other}
      end
    end)
  end

  def map(map, fun) when is_map(map) and is_function(fun, 2) do
    Map.new(map, fn {k, v} ->
      case fun.(k, v) do
        {nk, nv} -> {nk, nv}
        other -> {k, other}
      end
    end)
  end

  def pluck(list, key) when is_list(list) do
    Enum.map(list, fn
      map when is_map(map) -> get(map, key)
      _ -> nil
    end)
  end

  defp put_nested(container, [key], value) do
    key = decode_path_segment(key)
    put_child(container, key, value)
  end

  defp put_nested(container, [key | rest], value) do
    key = decode_path_segment(key)
    child = get_child(container, key)

    child =
      cond do
        is_map(child) or is_list(child) -> child
        match?({_, ""}, Integer.parse(hd(rest))) -> []
        true -> %{}
      end

    put_child(container, key, put_nested(child, rest, value))
  end

  defp delete_nested(container, [key]) do
    key = decode_path_segment(key)
    drop_child(container, key)
  end

  defp delete_nested(container, [key | rest]) do
    key = decode_path_segment(key)
    child = get_child(container, key)

    cond do
      is_map(child) or is_list(child) ->
        put_child(container, key, delete_nested(child, rest))

      true ->
        container
    end
  end

  defp get_child(map, key) when is_map(map) do
    Map.get(map, key) || Map.get(map, safe_atom(key))
  end

  defp get_child(list, key) when is_list(list) do
    case Integer.parse(to_string(key)) do
      {idx, ""} when idx >= 0 and idx < length(list) -> Enum.at(list, idx)
      _ -> nil
    end
  end

  defp get_child(_, _), do: nil

  defp put_child(map, key, value) when is_map(map), do: Map.put(map, key, value)

  defp put_child(list, key, value) when is_list(list) do
    case Integer.parse(to_string(key)) do
      {idx, ""} when idx >= 0 ->
        list =
          if idx >= length(list),
            do: list ++ List.duplicate(nil, idx - length(list) + 1),
            else: list

        List.replace_at(list, idx, value)

      _ ->
        list
    end
  end

  defp put_child(_, _key, value), do: value

  defp drop_child(map, key) when is_map(map) do
    Map.delete(map, key) |> Map.delete(safe_atom(key))
  end

  defp drop_child(list, key) when is_list(list) do
    case Integer.parse(to_string(key)) do
      {idx, ""} when idx >= 0 and idx < length(list) -> List.delete_at(list, idx)
      _ -> list
    end
  end

  defp drop_child(other, _), do: other

  defp safe_atom(key) do
    String.to_existing_atom(key)
  rescue
    ArgumentError -> key
  end
end
