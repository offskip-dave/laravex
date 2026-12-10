defmodule Laravex.Translation do
  @moduledoc "Laravel-style __() translation loader from lang/{locale}/*.exs with fallback."

  def get(key, replace \\ %{}, locale \\ nil) do
    locale = locale || Laravex.Config.Repository.get("app.locale", "en")
    fallback = Laravex.Config.Repository.get("app.fallback_locale", "en")
    {group, item} = split_key(key)

    text =
      case lookup(locale, group, item) do
        nil when locale != fallback -> lookup(fallback, group, item) || key
        nil -> key
        found -> found
      end

    Enum.reduce(replace || %{}, to_string(text), fn {k, v}, acc ->
      String.replace(acc, ":" <> to_string(k), to_string(v))
    end)
  end

  @doc "Choose a pluralized translation line (Laravel `Translator::choice`)."
  def choice(key, number, replace \\ %{}, locale \\ nil) do
    locale = locale_for_choice(key, locale)
    line = get(key, replace, locale)
    choose_plural(line, number)
  end

  def determine_locales_using(fun) when is_function(fun, 1) do
    Process.put(:laravex_determine_locales, fun)
    :ok
  end

  defp locale_for_choice(key, locale) do
    locale = locale || Laravex.Config.Repository.get("app.locale", "en")
    fallback = Laravex.Config.Repository.get("app.fallback_locale", "en")

    candidates =
      [locale | locale_array(locale)]
      |> Enum.uniq()

    Enum.find(candidates, fallback, fn candidate -> has?(key, candidate) end)
  end

  defp locale_array(locale) do
    base = [to_string(locale)]

    determined =
      case Process.get(:laravex_determine_locales) do
        fun when is_function(fun, 1) -> fun.(base)
        _ -> base
      end

    determined
    |> List.wrap()
    |> Enum.map(&to_string/1)
  end

  defp choose_plural(line, number) when is_binary(line) do
    parts = String.split(line, "|")

    cond do
      length(parts) == 1 -> line
      number == 1 -> hd(parts) |> String.trim()
      true -> List.last(parts) |> String.trim()
    end
  end

  defp choose_plural(line, _number), do: to_string(line)

  def has?(key, locale \\ nil) do
    locale = locale || Laravex.Config.Repository.get("app.locale", "en")
    {group, item} = split_key(key)
    not is_nil(lookup(locale, group, item))
  end

  defp lookup(locale, group, item) do
    map = load_group(locale, group)
    Map.get(map, item) || Map.get(map, String.to_atom(item))
  end

  defp split_key(key) do
    case String.split(to_string(key), ".", parts: 2) do
      [g, i] -> {g, i}
      [i] -> {"messages", i}
    end
  end

  defp load_group(locale, group) do
    path =
      Path.join([
        Laravex.Foundation.Application.base_path(),
        "lang",
        to_string(locale),
        "#{group}.exs"
      ])

    if File.exists?(path) do
      {val, _} = Code.eval_file(path)
      if is_map(val), do: val, else: %{}
    else
      %{}
    end
  end
end
