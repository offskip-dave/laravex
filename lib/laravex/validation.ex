defmodule Laravex.Validation do
  @moduledoc "Laravel-style validation rules with session flash helpers."

  defmodule Error do
    defexception [:errors]
    def message(%{errors: errors}), do: "The given data was invalid. " <> inspect(errors)
  end

  defmodule Failed do
    @moduledoc "Raised to redirect back with errors (web) or return 422 (JSON)."
    defexception [:errors, :request]

    def message(_), do: "The given data was invalid."
  end

  def validate(data, rules, opts \\ []) when is_map(data) and is_map(rules) do
    # Expand wildcards first so exclude rules target concrete paths, including
    # map keys that contain dots or asterisks (#62858).
    rules = expand_nested_rules(data, rules)
    {rules, excluded} = apply_exclusions(data, rules)

    errors =
      Enum.reduce(rules, %{}, fn {field, rule_spec}, acc ->
        field = to_string(field)
        value = field_value(data, field)
        field_errors = check(field, value, normalize_rules(rule_spec), data, opts)

        if field_errors == [] do
          acc
        else
          Map.put(acc, field, field_errors)
        end
      end)

    if map_size(errors) == 0 do
      validated =
        Enum.reduce(MapSet.to_list(excluded), only_rule_keys(data, rules), fn path, acc ->
          Laravex.Support.Arr.forget(acc, path)
        end)

      {:ok, validated}
    else
      {:error, errors}
    end
  end

  def validate!(data, rules, opts \\ []) do
    case validate(data, rules, opts) do
      {:ok, data} -> data
      {:error, errors} -> raise Error, errors: errors
    end
  end

  @doc """
  Validate request params. On failure, flashes `_errors` and `_old`.
  For non-JSON requests, raises `Failed` so the kernel can redirect back.

  Options: `:messages` and `:attributes` maps (FormRequest `messages/0`, `attributes/0`).
  """
  def validate_request(request, rules, opts \\ []) do
    # Merge files so blank input values are replaced by uploads (Laravel #62521).
    data = merge_files_with_input(request.params || %{}, request.files || %{})

    case validate(data, rules, opts) do
      {:ok, validated} ->
        {:ok, validated, request}

      {:error, errors} ->
        request = flash_errors(request, errors)
        Process.put(:laravex_request, request)

        if Laravex.Http.Request.expects_json?(request) do
          {:error, errors, request}
        else
          raise Failed, errors: errors, request: request
        end
    end
  end

  @doc false
  def merge_files_with_input(input, files) when is_map(input) and is_map(files) do
    Enum.reduce(files, input, fn {key, value}, acc ->
      key = to_string(key)

      case Map.fetch(acc, key) do
        :error ->
          Map.put(acc, key, value)

        {:ok, input_value} ->
          cond do
            Laravex.Support.Helpers.blank?(input_value) ->
              Map.put(acc, key, value)

            is_map(input_value) and is_map(value) ->
              Map.put(acc, key, merge_files_with_input(input_value, value))

            true ->
              acc
          end
      end
    end)
  end

  def only_rule_keys(data, rules) when is_map(data) and is_map(rules) do
    keys = rules |> Map.keys() |> Enum.map(&to_string/1)

    Enum.reduce(keys, %{}, fn key, acc ->
      if String.contains?(key, ".") do
        case Laravex.Support.Arr.get(data, key, :__missing__) do
          :__missing__ -> acc
          value -> Laravex.Support.Arr.set(acc, key, value)
        end
      else
        cond do
          Map.has_key?(data, key) ->
            Map.put(acc, key, Map.get(data, key))

          Map.has_key?(data, String.to_atom(key)) ->
            Map.put(acc, key, Map.get(data, String.to_atom(key)))

          true ->
            acc
        end
      end
    end)
  end

  defp field_value(data, field) do
    if String.contains?(field, ".") do
      Laravex.Support.Arr.get(data, field)
    else
      Map.get(data, field) || Map.get(data, String.to_atom(field))
    end
  end

  defp apply_exclusions(data, rules) do
    Enum.reduce(rules, {%{}, MapSet.new()}, fn {field, spec}, {kept, excluded} ->
      field = to_string(field)
      list = normalize_rules(spec)
      {exclude_rules, other_rules} = Enum.split_with(list, &exclude_rule?/1)

      if Enum.any?(exclude_rules, &exclude_applies?(&1, data, field)) do
        # Exclude the concrete attribute path (placeholder-safe) (#62858).
        {kept, MapSet.put(excluded, field)}
      else
        {Map.put(kept, field, other_rules), excluded}
      end
    end)
  end

  defp exclude_rule?("exclude_if:" <> _), do: true
  defp exclude_rule?("exclude_unless:" <> _), do: true
  defp exclude_rule?("exclude_with:" <> _), do: true
  defp exclude_rule?("exclude_without:" <> _), do: true
  defp exclude_rule?("exclude"), do: true
  defp exclude_rule?(_), do: false

  defp exclude_applies?("exclude", _data, _field), do: true

  defp exclude_applies?("exclude_if:" <> rest, data, _field) do
    case String.split(rest, ",", parts: 2) do
      [other, expected] ->
        to_string(field_value(data, String.trim(other)) || "") == String.trim(expected)

      _ ->
        false
    end
  end

  defp exclude_applies?("exclude_unless:" <> rest, data, _field) do
    case String.split(rest, ",", parts: 2) do
      [other, expected] ->
        to_string(field_value(data, String.trim(other)) || "") != String.trim(expected)

      _ ->
        false
    end
  end

  defp exclude_applies?("exclude_with:" <> rest, data, _field) do
    rest
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.any?(&filled_field?(data, &1))
  end

  defp exclude_applies?("exclude_without:" <> rest, data, _field) do
    rest
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.any?(&(not filled_field?(data, &1)))
  end

  defp exclude_applies?(_, _, _), do: false

  defp expand_nested_rules(data, rules) do
    Enum.reduce(rules, %{}, fn {field, spec}, acc ->
      field = to_string(field)

      if String.contains?(field, "*") do
        Map.merge(acc, expand_wildcard(data, field, spec))
      else
        Map.put(acc, field, spec)
      end
    end)
  end

  defp expand_wildcard(data, pattern, spec) do
    pattern
    |> concrete_paths(data)
    |> Map.new(fn path ->
      {path, rewrite_wildcard_rule_params(spec, pattern, path)}
    end)
  end

  # Rewrite `foo.*.bar` references inside rules to the concrete path segments (#62928).
  defp rewrite_wildcard_rule_params(spec, pattern, path) do
    pattern_parts = String.split(pattern, ".")
    path_parts = String.split(path, ".")

    replacements =
      pattern_parts
      |> Enum.with_index()
      |> Enum.filter(fn {part, _} -> part == "*" end)
      |> Enum.map(fn {_, idx} -> {idx, Enum.at(path_parts, idx)} end)

    rewrite_fun = fn text ->
      Enum.reduce(replacements, text, fn {idx, _segment}, acc ->
        # Replace the Nth "*" that aligns with the field pattern's wildcard slots
        # by rewriting sibling refs that share the same leading pattern.
        leading = pattern_parts |> Enum.take(idx) |> Enum.join(".")
        leading = if leading == "", do: "*", else: leading <> ".*"

        concrete_leading =
          path_parts |> Enum.take(idx + 1) |> Enum.join(".")

        String.replace(acc, leading, concrete_leading)
      end)
    end

    case spec do
      bin when is_binary(bin) ->
        rewrite_fun.(bin)

      list when is_list(list) ->
        Enum.map(list, fn item -> if is_binary(item), do: rewrite_fun.(item), else: item end)

      other ->
        other
    end
  end

  defp concrete_paths(pattern, data) do
    do_concrete(String.split(pattern, "."), data, [])
  end

  defp do_concrete([], _data, acc), do: [Enum.join(Enum.reverse(acc), ".")]

  defp do_concrete(["*" | rest], data, acc) when is_list(data) do
    data
    |> Enum.with_index()
    |> Enum.flat_map(fn {item, idx} ->
      do_concrete(rest, item, [to_string(idx) | acc])
    end)
  end

  defp do_concrete(["*" | rest], data, acc) when is_map(data) do
    Enum.flat_map(data, fn {k, item} ->
      segment = Laravex.Support.Arr.encode_path_segment(k)
      do_concrete(rest, item, [segment | acc])
    end)
  end

  defp do_concrete(["*" | _rest], _data, _acc), do: []

  defp do_concrete([part | rest], data, acc) when is_map(data) do
    part = Laravex.Support.Arr.decode_path_segment(part)
    value = Map.get(data, part) || Map.get(data, String.to_atom(part))

    if is_nil(value) and rest != [] do
      []
    else
      do_concrete(rest, value, [Laravex.Support.Arr.encode_path_segment(part) | acc])
    end
  end

  defp do_concrete([part | rest], data, acc) when is_list(data) do
    case Integer.parse(part) do
      {idx, ""} when idx >= 0 and idx < length(data) ->
        do_concrete(rest, Enum.at(data, idx), [part | acc])

      _ ->
        if rest == [], do: [Enum.join(Enum.reverse([part | acc]), ".")], else: []
    end
  end

  defp do_concrete([part | rest], _data, acc) do
    # Leaf missing parent — still emit path so required can fail
    if rest == [], do: [Enum.join(Enum.reverse([part | acc]), ".")], else: []
  end

  def flash_errors(request, errors) do
    request
    |> Laravex.Session.Store.put("_errors", errors)
    |> Laravex.Session.Store.put("_old", request.params)
    |> then(fn r -> %{r | errors: errors, old: request.params} end)
  end

  defp normalize_rules(rules) when is_binary(rules), do: String.split(rules, "|", trim: true)
  defp normalize_rules(rules) when is_list(rules), do: rules
  defp normalize_rules(rule) when is_atom(rule), do: [rule]
  defp normalize_rules(other), do: [other]

  defp check(field, value, rules, data, opts) do
    rule_strs = Enum.map(rules, &rule_name/1)

    if "sometimes" in rule_strs and not field_present?(data, field) do
      []
    else
      {bail?, rules} = extract_bail(rules)
      # Sibling rules for dimensions SVG allow-list (#62716).
      Process.put({:laravex_field_rules, field}, rules)

      Enum.reduce_while(rules, [], fn rule, acc ->
        msgs =
          check_rule(field, value, rule, data)
          |> Enum.map(&format_error(field, rule_name(rule), &1, opts))

        cond do
          msgs == [] ->
            {:cont, acc}

          bail? ->
            {:halt, acc ++ msgs}

          true ->
            {:cont, acc ++ msgs}
        end
      end)
    end
  end

  defp extract_bail(rules) do
    if Enum.any?(rules, fn r -> rule_name(r) == "bail" end) do
      {true, Enum.reject(rules, fn r -> rule_name(r) == "bail" end)}
    else
      {false, rules}
    end
  end

  defp format_error(field, rule, msg, opts) do
    msgs = stringify_keys(Keyword.get(opts, :messages, %{}))
    attrs = stringify_keys(Keyword.get(opts, :attributes, %{}))
    label = Map.get(attrs, field) || humanize_field(field)

    custom = Map.get(msgs, "#{field}.#{rule}") || Map.get(msgs, field)
    base = if is_binary(custom), do: custom, else: msg

    replace_placeholders(base, %{
      ":attribute" => label,
      ":Attribute" => label
    })
    |> replace_field_label(field, label)
  end

  # Replace placeholders in a single pass so replacement values are not rewritten (#62762).
  defp replace_placeholders(message, replacements) when is_binary(message) do
    pattern =
      replacements
      |> Map.keys()
      |> Enum.map(&Regex.escape/1)
      |> Enum.join("|")

    if pattern == "" do
      message
    else
      Regex.replace(~r/#{pattern}/, message, fn match -> Map.get(replacements, match, match) end)
    end
  end

  defp replace_field_label(message, field, label) do
    message
    |> String.replace("The #{field} ", "The #{label} ")
    |> String.replace("the #{field} ", "the #{label} ")
    |> String.replace("selected #{field} ", "selected #{label} ")
    |> String.replace(" #{field} ", " #{label} ")
    |> String.replace(" #{field}.", " #{label}.")
  end

  defp humanize_field(field) do
    field |> to_string() |> String.replace("_", " ") |> String.replace(".", " ")
  end

  defp stringify_keys(map) when is_map(map) do
    Map.new(map, fn {k, v} -> {to_string(k), v} end)
  end

  defp stringify_keys(_), do: %{}

  defp check_rule(field, value, rule, data) do
    case rule do
      %{__struct__: Laravex.Validation.Rule.Database} = db_rule ->
        Laravex.Validation.Rule.Database.validate(field, value, db_rule)

      %{__struct__: mod} = struct_rule when is_atom(mod) ->
        cond do
          function_exported?(mod, :passes?, 2) ->
            if mod.passes?(struct_rule, value),
              do: [],
              else: [Map.get(struct_rule, :message) || "The #{field} is invalid."]

          true ->
            run_rule_module(field, value, data, mod)
        end

      mod when is_atom(mod) and mod not in [nil, true, false] ->
        run_rule_module(field, value, data, mod)

      "required" ->
        if blank?(value), do: ["The #{field} field is required."], else: []

      "required_if:" <> rest ->
        conditional_required(field, value, data, rest, :if)

      "required_unless:" <> rest ->
        conditional_required(field, value, data, rest, :unless)

      "required_with:" <> rest ->
        required_with_rule(field, value, data, rest, :any)

      "required_with_all:" <> rest ->
        required_with_rule(field, value, data, rest, :all)

      "required_without:" <> rest ->
        required_without_rule(field, value, data, rest, :any)

      "required_without_all:" <> rest ->
        required_without_rule(field, value, data, rest, :all)

      "prohibited" ->
        if blank?(value), do: [], else: ["The #{field} field is prohibited."]

      "prohibited_if:" <> rest ->
        conditional_prohibited(field, value, data, rest, :if)

      "prohibited_unless:" <> rest ->
        conditional_prohibited(field, value, data, rest, :unless)

      "sometimes" ->
        []

      "date" ->
        if is_nil(value) or blank?(value) or valid_date?(value),
          do: [],
          else: ["The #{field} field must be a valid date."]

      "date_format:" <> format ->
        if is_nil(value) or blank?(value) or match_date_format?(value, format),
          do: [],
          else: ["The #{field} field must match the format #{format}."]

      "string" ->
        if is_nil(value) or is_binary(value),
          do: [],
          else: ["The #{field} field must be a string."]

      "email" ->
        if is_nil(value) or (is_binary(value) and Laravex.Support.Str.is_email?(value)),
          do: [],
          else: ["The #{field} field must be a valid email."]

      "confirmed" ->
        other =
          Map.get(data, field <> "_confirmation") ||
            Map.get(data, String.to_atom(field <> "_confirmation"))

        if to_string(value || "") == to_string(other || ""),
          do: [],
          else: ["The #{field} confirmation does not match."]

      "min:" <> n ->
        min_rule(field, value, String.to_integer(n))

      "max:" <> n ->
        max_rule(field, value, String.to_integer(n))

      "integer" ->
        if is_nil(value) or is_integer(value) or
             (is_binary(value) and match?({_, ""}, Integer.parse(value))),
           do: [],
           else: ["The #{field} field must be an integer."]

      "numeric" ->
        if is_nil(value) or numeric?(value),
          do: [],
          else: ["The #{field} field must be a number."]

      "decimal" ->
        decimal_rule(field, value, nil)

      "decimal:" <> rest ->
        decimal_rule(field, value, rest)

      "multiple_of:" <> n ->
        multiple_of_rule(field, value, String.trim(n))

      "boolean" ->
        if value in [true, false, 1, 0, "1", "0", "true", "false", nil],
          do: [],
          else: ["The #{field} field must be true or false."]

      "nullable" ->
        []

      "present" ->
        if field_present?(data, field),
          do: [],
          else: ["The #{field} field must be present."]

      "present_if:" <> rest ->
        conditional_present(field, data, rest, :if)

      "present_unless:" <> rest ->
        conditional_present(field, data, rest, :unless)

      "missing" ->
        if field_present?(data, field),
          do: ["The #{field} field must be missing."],
          else: []

      "missing_if:" <> rest ->
        conditional_missing(field, data, rest, :if)

      "missing_unless:" <> rest ->
        conditional_missing(field, data, rest, :unless)

      "prohibits:" <> rest ->
        prohibits_rule(field, value, data, rest)

      "url" ->
        if is_nil(value) or blank?(value) or valid_url?(value),
          do: [],
          else: ["The #{field} field must be a valid URL."]

      "uuid" ->
        if is_nil(value) or blank?(value) or valid_uuid?(value),
          do: [],
          else: ["The #{field} field must be a valid UUID."]

      "ulid" ->
        if is_nil(value) or blank?(value) or Laravex.Support.Str.is_ulid?(value),
          do: [],
          else: ["The #{field} field must be a valid ULID."]

      "mac_address" ->
        if is_nil(value) or blank?(value) or Laravex.Support.Str.is_mac_address?(value),
          do: [],
          else: ["The #{field} field must be a valid MAC address."]

      "after:" <> other ->
        date_compare_rule(field, value, data, String.trim(other), :after)

      "before:" <> other ->
        date_compare_rule(field, value, data, String.trim(other), :before)

      "after_or_equal:" <> other ->
        date_compare_rule(field, value, data, String.trim(other), :after_or_equal)

      "before_or_equal:" <> other ->
        date_compare_rule(field, value, data, String.trim(other), :before_or_equal)

      "file" ->
        case value do
          %Laravex.Http.UploadedFile{} -> []
          nil -> []
          _ -> ["The #{field} field must be a file."]
        end

      "image" ->
        image_rule(field, value, "")

      "image:" <> opts ->
        image_rule(field, value, opts)

      "dimensions:" <> rest ->
        dimensions_rule(field, value, rest)

      "mimes:" <> list ->
        mime_ext_rule(field, value, list)

      "extensions:" <> list ->
        mime_ext_rule(field, value, list)

      "mimetypes:" <> list ->
        mimetype_rule(field, value, list)

      "in:" <> list ->
        allowed = String.split(list, ",")

        if is_nil(value) or to_string(value) in allowed,
          do: [],
          else: ["The selected #{field} is invalid."]

      "regex:" <> pattern ->
        {:ok, re} = Regex.compile(pattern)

        if is_nil(value) or (is_binary(value) and Regex.match?(re, value)),
          do: [],
          else: ["The #{field} format is invalid."]

      "not_regex:" <> pattern ->
        not_regex_rule(field, value, pattern)

      "unique:" <> rest ->
        unique_error(field, value, rest)

      "exists:" <> rest ->
        exists_error(field, value, rest)

      "array" ->
        if is_nil(value) or is_list(value) or is_map(value),
          do: [],
          else: ["The #{field} field must be an array."]

      "required_array_keys:" <> rest ->
        required_array_keys_rule(field, value, rest)

      "doesnt_contain:" <> rest ->
        does_not_contain_rule(field, value, rest)

      "does_not_contain:" <> rest ->
        does_not_contain_rule(field, value, rest)

      "contains:" <> rest ->
        contains_rule(field, value, rest)

      "filled" ->
        if blank?(value), do: ["The #{field} field must have a value."], else: []

      "same:" <> other_field ->
        other = Map.get(data, other_field) || Map.get(data, String.to_atom(other_field))

        if to_string(value || "") == to_string(other || ""),
          do: [],
          else: ["The #{field} and #{other_field} must match."]

      "between:" <> rest ->
        case String.split(rest, ",") do
          [a, b] ->
            min = String.to_integer(String.trim(a))
            max = String.to_integer(String.trim(b))

            cond do
              is_binary(value) and (String.length(value) < min or String.length(value) > max) ->
                ["The #{field} field must be between #{min} and #{max} characters."]

              is_integer(value) and (value < min or value > max) ->
                ["The #{field} field must be between #{min} and #{max}."]

              true ->
                []
            end

          _ ->
            []
        end

      "digits:" <> n ->
        len = String.to_integer(n)

        if is_binary(value) and Regex.match?(~r/^\d+$/, value) and String.length(value) == len,
          do: [],
          else: ["The #{field} field must be #{len} digits."]

      "digits_between:" <> rest ->
        case String.split(rest, ",") do
          [a, b] ->
            min = String.to_integer(String.trim(a))
            max = String.to_integer(String.trim(b))

            if is_binary(value) and Regex.match?(~r/^\d+$/, value) and
                 String.length(value) >= min and String.length(value) <= max,
               do: [],
               else: ["The #{field} field must be between #{min} and #{max} digits."]

          _ ->
            []
        end

      "accepted" ->
        if value in [true, 1, "1", "true", "yes", "on"],
          do: [],
          else: ["The #{field} must be accepted."]

      "accepted_if:" <> rest ->
        conditional_accepted(field, value, data, rest, :accepted)

      "declined" ->
        if value in [false, 0, "0", "false", "no", "off"],
          do: [],
          else: ["The #{field} must be declined."]

      "declined_if:" <> rest ->
        conditional_accepted(field, value, data, rest, :declined)

      "distinct" ->
        distinct_rule(field, value)

      "alpha" ->
        if is_nil(value) or blank?(value) or
             (is_binary(value) and Regex.match?(~r/^\p{L}+$/u, value)),
           do: [],
           else: ["The #{field} field must only contain letters."]

      "alpha_num" ->
        if is_nil(value) or blank?(value) or
             (is_binary(value) and Regex.match?(~r/^[\p{L}0-9]+$/u, value)),
           do: [],
           else: ["The #{field} field must only contain letters and numbers."]

      "alpha_dash" ->
        if is_nil(value) or blank?(value) or
             (is_binary(value) and Regex.match?(~r/^[\p{L}0-9_-]+$/u, value)),
           do: [],
           else: [
             "The #{field} field must only contain letters, numbers, dashes and underscores."
           ]

      "ascii" ->
        if is_nil(value) or blank?(value) or
             (is_binary(value) and Regex.match?(~r/^[\x00-\x7F]*$/, value)),
           do: [],
           else: ["The #{field} field must contain only ASCII characters."]

      "hex_color" ->
        if is_nil(value) or blank?(value) or
             (is_binary(value) and
                Regex.match?(~r/^#?(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/, value)),
           do: [],
           else: ["The #{field} field must be a valid hexadecimal color."]

      "different:" <> other_field ->
        other = Map.get(data, other_field) || Map.get(data, String.to_atom(other_field))

        if to_string(value || "") != to_string(other || ""),
          do: [],
          else: ["The #{field} and #{other_field} must be different."]

      "not_in:" <> list ->
        not_in_rule(field, value, list)

      "gt:" <> other ->
        compare_numeric_rule(field, value, data, String.trim(other), :gt)

      "gte:" <> other ->
        compare_numeric_rule(field, value, data, String.trim(other), :gte)

      "lt:" <> other ->
        compare_numeric_rule(field, value, data, String.trim(other), :lt)

      "lte:" <> other ->
        compare_numeric_rule(field, value, data, String.trim(other), :lte)

      "starts_with:" <> list ->
        string_affix_rule(field, value, list, :starts_with)

      "ends_with:" <> list ->
        string_affix_rule(field, value, list, :ends_with)

      "doesnt_start_with:" <> list ->
        string_affix_rule(field, value, list, :doesnt_start_with)

      "doesnt_end_with:" <> list ->
        string_affix_rule(field, value, list, :doesnt_end_with)

      "lowercase" ->
        case_rule(field, value, :lowercase)

      "uppercase" ->
        case_rule(field, value, :uppercase)

      "size:" <> n ->
        size = String.to_integer(n)

        cond do
          is_binary(value) and String.length(value) == size -> []
          is_list(value) and length(value) == size -> []
          true -> ["The #{field} field must be #{size}."]
        end

      "bail" ->
        []

      "json" ->
        if is_nil(value) or blank?(value) or valid_json?(value),
          do: [],
          else: ["The #{field} field must be a valid JSON string."]

      "ip" ->
        if is_nil(value) or blank?(value) or valid_ip?(value),
          do: [],
          else: ["The #{field} field must be a valid IP address."]

      "ipv4" ->
        if is_nil(value) or blank?(value) or valid_ipv4?(value),
          do: [],
          else: ["The #{field} field must be a valid IPv4 address."]

      "ipv6" ->
        if is_nil(value) or blank?(value) or valid_ipv6?(value),
          do: [],
          else: ["The #{field} field must be a valid IPv6 address."]

      "password" ->
        password_rule(field, value, [])

      "password:" <> rest ->
        flags = rest |> String.split(",") |> Enum.map(&String.trim/1)
        password_rule(field, value, flags)

      "current_password" ->
        current_password_rule(field, value)

      other ->
        custom_rule(field, value, other)
    end
  end

  defp current_password_rule(_field, value) when is_nil(value) or value == "" do
    ["The password is incorrect."]
  end

  defp current_password_rule(_field, value) do
    request = Process.get(:laravex_request)
    user = if request, do: Laravex.Auth.Guard.user(request), else: nil

    cond do
      is_nil(user) ->
        ["The password is incorrect."]

      Laravex.Hashing.Hash.check(to_string(value), Map.get(user, :password) || "") ->
        []

      true ->
        ["The password is incorrect."]
    end
  end

  defp password_rule(_field, value, _flags) when is_nil(value) or value == "", do: []

  defp password_rule(field, value, flags) do
    value = to_string(value)
    min = password_min(flags)

    []
    |> then(fn errs ->
      if String.length(value) < min,
        do: ["The #{field} field must be at least #{min} characters." | errs],
        else: errs
    end)
    |> then(fn errs ->
      if "letters" in flags and not Regex.match?(~r/\p{L}/u, value),
        do: ["The #{field} field must contain at least one letter." | errs],
        else: errs
    end)
    |> then(fn errs ->
      if "mixed" in flags and
           not (Regex.match?(~r/\p{Ll}/u, value) and Regex.match?(~r/\p{Lu}/u, value)),
         do: ["The #{field} field must contain both uppercase and lowercase letters." | errs],
         else: errs
    end)
    |> then(fn errs ->
      if "numbers" in flags and not Regex.match?(~r/\d/, value),
        do: ["The #{field} field must contain at least one number." | errs],
        else: errs
    end)
    |> then(fn errs ->
      if "symbols" in flags and not Regex.match?(~r/[^\p{L}\d\s]/u, value),
        do: ["The #{field} field must contain at least one symbol." | errs],
        else: errs
    end)
    |> Enum.reverse()
  end

  defp password_min(flags) do
    case Enum.find_index(flags, &(&1 == "min" or String.starts_with?(&1, "min"))) do
      nil ->
        8

      idx ->
        case Enum.at(flags, idx) do
          "min" ->
            case Enum.at(flags, idx + 1) do
              n when is_binary(n) ->
                case Integer.parse(n) do
                  {i, _} -> i
                  _ -> 8
                end

              _ ->
                8
            end

          "min:" <> n ->
            String.to_integer(String.trim(n))

          "min," <> n ->
            String.to_integer(String.trim(n))

          _ ->
            8
        end
    end
  end

  defp valid_json?(value) when is_binary(value) do
    case Laravex.Support.JSON.decode(value) do
      {:ok, _} -> true
      _ -> false
    end
  end

  defp valid_json?(_), do: false

  defp valid_ip?(value), do: valid_ipv4?(value) or valid_ipv6?(value)

  defp valid_ipv4?(value) when is_binary(value) do
    case :inet.parse_ipv4_address(String.to_charlist(value)) do
      {:ok, _} -> true
      _ -> false
    end
  end

  defp valid_ipv4?(_), do: false

  defp valid_ipv6?(value) when is_binary(value) do
    case :inet.parse_ipv6_address(String.to_charlist(value)) do
      {:ok, _} -> true
      _ -> false
    end
  end

  defp valid_ipv6?(_), do: false

  defp compare_numeric_rule(field, value, data, other, op) do
    if is_nil(value) or blank?(value) do
      []
    else
      other_val =
        cond do
          field_present?(data, other) ->
            Map.get(data, other) || Map.get(data, String.to_atom(other))

          match?({_, ""}, Float.parse(other)) or match?({_, ""}, Integer.parse(other)) ->
            other

          true ->
            Map.get(data, other) || Map.get(data, String.to_atom(other)) || other
        end

      left = to_number(value)
      right = to_number(other_val)

      cond do
        left == :invalid or right == :invalid ->
          ["The #{field} field must be a number."]

        not (numeric?(value) and numeric?(other_val)) ->
          []

        op == :gt and left > right ->
          []

        op == :gte and left >= right ->
          []

        op == :lt and left < right ->
          []

        op == :lte and left <= right ->
          []

        true ->
          label =
            case op do
              :gt -> "greater than"
              :gte -> "greater than or equal to"
              :lt -> "less than"
              :lte -> "less than or equal to"
            end

          ["The #{field} field must be #{label} #{other}."]
      end
    end
  end

  defp rule_name(rule) when is_binary(rule), do: rule |> String.split(":", parts: 2) |> hd()
  defp rule_name(rule) when is_atom(rule), do: to_string(rule)

  defp rule_name(%{__struct__: Laravex.Validation.Rule.Database, type: type}),
    do: to_string(type)

  defp rule_name(%{__struct__: mod}), do: to_string(mod)
  defp rule_name(_), do: ""

  defp field_present?(data, field) do
    if String.contains?(to_string(field), ".") do
      Laravex.Support.Arr.get(data, field, :__missing__) != :__missing__
    else
      Map.has_key?(data, field) or Map.has_key?(data, String.to_atom(field))
    end
  end

  defp data_get(data, field), do: field_value(data, to_string(field))

  defp filled_field?(data, field) do
    not blank?(field_value(data, String.trim(to_string(field))))
  end

  defp required_with_rule(field, value, data, rest, mode) do
    others = rest |> String.split(",") |> Enum.map(&String.trim/1)

    present? =
      case mode do
        :any -> Enum.any?(others, &filled_field?(data, &1))
        :all -> Enum.all?(others, &filled_field?(data, &1))
      end

    if present? and blank?(value) do
      ["The #{field} field is required when #{Enum.join(others, " / ")} is present."]
    else
      []
    end
  end

  defp required_without_rule(field, value, data, rest, mode) do
    others = rest |> String.split(",") |> Enum.map(&String.trim/1)

    missing? =
      case mode do
        :any -> Enum.any?(others, &(not filled_field?(data, &1)))
        :all -> Enum.all?(others, &(not filled_field?(data, &1)))
      end

    if missing? and blank?(value) do
      ["The #{field} field is required when #{Enum.join(others, " / ")} is not present."]
    else
      []
    end
  end

  defp conditional_required(field, value, data, rest, mode) do
    case String.split(rest, ",", parts: 2) do
      [other, expected] ->
        other = String.trim(other)
        expected = String.trim(expected)
        other_val = to_string(data_get(data, other) || "")
        match? = other_val == expected

        required? =
          case mode do
            :if -> match?
            :unless -> not match?
          end

        if required? and blank?(value) do
          msg =
            case mode do
              :if -> "The #{field} field is required when #{other} is #{expected}."
              :unless -> "The #{field} field is required unless #{other} is #{expected}."
            end

          [msg]
        else
          []
        end

      _ ->
        []
    end
  end

  defp conditional_prohibited(field, value, data, rest, mode) do
    case String.split(rest, ",", parts: 2) do
      [other, expected] ->
        other = String.trim(other)
        expected = String.trim(expected)
        other_val = to_string(data_get(data, other) || "")
        match? = other_val == expected

        prohibited? =
          case mode do
            :if -> match?
            :unless -> not match?
          end

        if prohibited? and not blank?(value) do
          ["The #{field} field is prohibited."]
        else
          []
        end

      _ ->
        []
    end
  end

  defp conditional_present(field, data, rest, mode) do
    case String.split(rest, ",", parts: 2) do
      [other, expected] ->
        other = String.trim(other)
        expected = String.trim(expected)
        other_val = to_string(data_get(data, other) || "")
        match? = other_val == expected

        required? =
          case mode do
            :if -> match?
            :unless -> not match?
          end

        if required? and not field_present?(data, field) do
          ["The #{field} field must be present."]
        else
          []
        end

      _ ->
        []
    end
  end

  defp conditional_missing(field, data, rest, mode) do
    case String.split(rest, ",", parts: 2) do
      [other, expected] ->
        other = String.trim(other)
        expected = String.trim(expected)
        other_val = to_string(data_get(data, other) || "")
        match? = other_val == expected

        must_miss? =
          case mode do
            :if -> match?
            :unless -> not match?
          end

        if must_miss? and field_present?(data, field) do
          ["The #{field} field must be missing."]
        else
          []
        end

      _ ->
        []
    end
  end

  defp prohibits_rule(field, value, data, rest) do
    if blank?(value) do
      []
    else
      others = rest |> String.split(",") |> Enum.map(&String.trim/1)

      Enum.flat_map(others, fn other ->
        if field_present?(data, other) and filled_field?(data, other) do
          ["The #{other} field is prohibited when #{field} is present."]
        else
          []
        end
      end)
    end
  end

  defp required_array_keys_rule(field, value, rest) do
    keys = rest |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

    cond do
      is_nil(value) or blank?(value) ->
        []

      is_map(value) ->
        missing =
          Enum.reject(keys, fn k ->
            Map.has_key?(value, k) or Map.has_key?(value, String.to_atom(k))
          end)

        if missing == [],
          do: [],
          else: ["The #{field} field must contain entries for: #{Enum.join(keys, ", ")}."]

      is_list(value) ->
        # Associative list of {k,v} pairs or list of required key names present as values
        present =
          value
          |> Enum.flat_map(fn
            {k, _} -> [to_string(k)]
            k -> [to_string(k)]
          end)

        if Enum.all?(keys, &(&1 in present)),
          do: [],
          else: ["The #{field} field must contain entries for: #{Enum.join(keys, ", ")}."]

      true ->
        ["The #{field} field must be an array."]
    end
  end

  defp does_not_contain_rule(field, value, rest) do
    denied = rest |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

    cond do
      is_nil(value) or blank?(value) ->
        []

      is_list(value) and list_contains_stringified?(value, denied) ->
        ["The #{field} field contains a prohibited value."]

      not is_list(value) and contains_any?(value, denied) ->
        ["The #{field} field contains a prohibited value."]

      true ->
        []
    end
  end

  defp contains_rule(field, value, rest) do
    needed = rest |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

    cond do
      is_nil(value) or blank?(value) ->
        []

      is_list(value) and list_contains_stringified?(value, needed) ->
        []

      not is_list(value) and contains_any?(value, needed) ->
        []

      true ->
        ["The #{field} field must contain one of the following: #{Enum.join(needed, ", ")}."]
    end
  end

  # Compare list elements as strings against string parameters (#62704).
  defp list_contains_stringified?(list, needles) when is_list(list) do
    Enum.any?(list, fn element ->
      cond do
        is_list(element) or is_map(element) -> false
        true -> to_string(element) in needles
      end
    end)
  end

  defp contains_any?(value, needles) when is_binary(value) do
    Enum.any?(needles, &String.contains?(value, &1))
  end

  defp contains_any?(value, needles) when is_map(value) do
    vals = value |> Map.values() |> Enum.map(&to_string/1)
    keys = value |> Map.keys() |> Enum.map(&to_string/1)
    Enum.any?(needles, &(&1 in vals or &1 in keys))
  end

  defp contains_any?(_, _), do: false

  defp not_in_rule(_field, nil, _), do: []

  defp not_in_rule(field, value, list) do
    denied = list |> String.split(",") |> Enum.map(&String.trim/1)

    elements = if is_list(value), do: value, else: [value]

    if Enum.any?(elements, &value_matches_any_parameter?(&1, denied)) do
      ["The selected #{field} is invalid."]
    else
      []
    end
  end

  # Reject if equal as string or numerically (#62703). Nested arrays never match.
  defp value_matches_any_parameter?(value, _params) when is_list(value) or is_map(value),
    do: false

  defp value_matches_any_parameter?(value, params) do
    value_s = to_string(value)

    Enum.any?(params, fn param ->
      param_s = to_string(param)

      value_s == param_s or
        (numeric?(value_s) and numeric?(param_s) and to_number(value_s) == to_number(param_s))
    end)
  end

  defp string_affix_rule(_field, value, _list, _op) when is_nil(value) or value == "", do: []

  defp string_affix_rule(field, value, list, op) do
    parts = String.split(list, ",")

    cond do
      not (is_binary(value) or is_number(value)) ->
        ["The #{field} field format is invalid."]

      true ->
        s = to_string(value)

        ok? =
          case op do
            :starts_with -> Enum.any?(parts, &String.starts_with?(s, &1))
            :ends_with -> Enum.any?(parts, &String.ends_with?(s, &1))
            :doesnt_start_with -> not Enum.any?(parts, &String.starts_with?(s, &1))
            :doesnt_end_with -> not Enum.any?(parts, &String.ends_with?(s, &1))
          end

        if ok? do
          []
        else
          label =
            case op do
              :starts_with -> "must start with"
              :ends_with -> "must end with"
              :doesnt_start_with -> "must not start with"
              :doesnt_end_with -> "must not end with"
            end

          ["The #{field} field #{label} one of the following: #{list}."]
        end
    end
  end

  defp case_rule(_field, value, _mode) when is_nil(value) or value == "", do: []

  defp case_rule(field, value, mode) do
    if not is_binary(value) do
      ["The #{field} field must be #{mode}."]
    else
      ok? =
        case mode do
          :lowercase -> value == String.downcase(value)
          :uppercase -> value == String.upcase(value)
        end

      if ok?, do: [], else: ["The #{field} field must be #{mode}."]
    end
  end

  defp image_rule(_field, nil, _), do: []

  defp image_rule(field, %Laravex.Http.UploadedFile{} = f, _opts) do
    if Laravex.Http.UploadedFile.image?(f),
      do: [],
      else: ["The #{field} field must be an image."]
  end

  defp image_rule(field, _value, _), do: ["The #{field} field must be an image."]

  defp valid_date?(value) when is_binary(value) do
    cond do
      match?({:ok, _}, Date.from_iso8601(value)) ->
        true

      match?({:ok, _, _}, DateTime.from_iso8601(value)) ->
        true

      Regex.match?(~r/^\d{4}-\d{2}-\d{2}/, value) ->
        case Date.from_iso8601(String.slice(value, 0, 10)) do
          {:ok, _} -> true
          _ -> false
        end

      true ->
        false
    end
  end

  defp valid_date?(%Date{}), do: true
  defp valid_date?(%DateTime{}), do: true
  defp valid_date?(%NaiveDateTime{}), do: true
  defp valid_date?(_), do: false

  defp match_date_format?(value, "Y-m-d") when is_binary(value),
    do: match?({:ok, _}, Date.from_iso8601(value))

  defp match_date_format?(value, "Y-m-d H:i:s") when is_binary(value) do
    case NaiveDateTime.from_iso8601(String.replace(value, " ", "T")) do
      {:ok, _} -> true
      _ -> false
    end
  end

  defp match_date_format?(value, format) when is_binary(value) and is_binary(format) do
    # Fallback: treat as ISO-ish when format unrecognized
    valid_date?(value)
  end

  defp match_date_format?(_, _), do: false

  defp unique_error(_field, nil, _), do: []
  defp unique_error(_field, "", _), do: []

  defp unique_error(field, value, rest) do
    {table, column, ignore_id} = parse_table_column(rest, field)

    q =
      Laravex.Database.Query.table(table)
      |> Laravex.Database.Query.where(column, value)

    q =
      if ignore_id do
        Laravex.Database.Query.where(q, "id", "!=", ignore_id)
      else
        q
      end

    if Laravex.Database.Query.exists?(q) do
      ["The #{field} has already been taken."]
    else
      []
    end
  rescue
    _ -> []
  end

  defp exists_error(_field, nil, _), do: []
  defp exists_error(_field, "", _), do: []

  defp exists_error(field, value, rest) do
    {table, column, _} = parse_table_column(rest, field)

    exists? =
      Laravex.Database.Query.table(table)
      |> Laravex.Database.Query.where(column, value)
      |> Laravex.Database.Query.exists?()

    if exists?, do: [], else: ["The selected #{field} is invalid."]
  rescue
    _ -> ["The selected #{field} is invalid."]
  end

  defp parse_table_column(rest, field) do
    parts = String.split(rest, ",")

    table = Enum.at(parts, 0) || field
    column = Enum.at(parts, 1) || field
    ignore = Enum.at(parts, 2)
    {table, column, ignore}
  end

  defp custom_rule(field, value, rule_name) do
    mod_name = "App.Rules." <> Macro.camelize(to_string(rule_name))

    mod =
      try do
        String.to_existing_atom("Elixir." <> mod_name)
      rescue
        ArgumentError -> Module.concat([mod_name])
      end

    run_rule_module(field, value, %{}, mod)
  end

  defp run_rule_module(field, value, data, mod) do
    case Code.ensure_loaded(mod) do
      {:module, ^mod} ->
        cond do
          function_exported?(mod, :passes?, 3) ->
            if mod.passes?(field, value, data), do: [], else: [rule_message(mod)]

          function_exported?(mod, :passes?, 2) ->
            if mod.passes?(field, value), do: [], else: [rule_message(mod)]

          function_exported?(mod, :validate, 3) ->
            case mod.validate(field, value, data) do
              :ok -> []
              {:error, msg} -> [msg]
              true -> []
              false -> [rule_message(mod)]
              _ -> []
            end

          true ->
            []
        end

      _ ->
        []
    end
  end

  defp rule_message(mod) do
    cond do
      function_exported?(mod, :message, 0) -> mod.message()
      true -> "validation failed"
    end
  end

  defp blank?(nil), do: true
  defp blank?(""), do: true
  defp blank?(_), do: false

  defp min_rule(field, %Laravex.Http.UploadedFile{size: size}, min) when is_integer(size) do
    # Laravel max/min for files are kilobytes
    if div(size, 1024) < min,
      do: ["The #{field} must be at least #{min} kilobytes."],
      else: []
  end

  defp min_rule(field, value, min) do
    cond do
      is_binary(value) and String.length(value) < min ->
        ["The #{field} field must be at least #{min} characters."]

      is_integer(value) and value < min ->
        ["The #{field} field must be at least #{min}."]

      numeric?(value) ->
        case to_number(value) do
          n when is_number(n) and n < min -> ["The #{field} field must be at least #{min}."]
          _ -> []
        end

      true ->
        []
    end
  end

  defp max_rule(field, %Laravex.Http.UploadedFile{size: size}, max) when is_integer(size) do
    if div(size, 1024) > max,
      do: ["The #{field} must not be greater than #{max} kilobytes."],
      else: []
  end

  defp max_rule(field, value, max) do
    cond do
      is_binary(value) and String.length(value) > max ->
        ["The #{field} field must not be greater than #{max} characters."]

      is_integer(value) and value > max ->
        ["The #{field} field must not be greater than #{max}."]

      numeric?(value) ->
        case to_number(value) do
          n when is_number(n) and n > max ->
            ["The #{field} field must not be greater than #{max}."]

          _ ->
            []
        end

      true ->
        []
    end
  end

  defp dimensions_rule(_field, nil, _), do: []
  defp dimensions_rule(_field, "", _), do: []

  defp dimensions_rule(field, %Laravex.Http.UploadedFile{} = file, spec) do
    if svg_upload?(file) do
      if allows_svg_for_dimensions?(field),
        do: [],
        else: ["The #{field} field has invalid image dimensions."]
    else
      case image_dimensions(file) do
        {:ok, width, height} ->
          parse_dimensions_spec(spec)
          |> Enum.reduce([], fn {key, limit}, acc ->
            acc ++ dimension_check(field, width, height, key, limit)
          end)

        :error ->
          ["The #{field} field must be an image."]
      end
    end
  end

  defp dimensions_rule(field, _value, _spec),
    do: ["The #{field} field must be an image."]

  defp svg_upload?(%Laravex.Http.UploadedFile{} = file) do
    ext = Laravex.Http.UploadedFile.extension(file)
    mime = String.downcase(to_string(Laravex.Http.UploadedFile.mime_type(file)))

    ext == "svg" or mime in ["image/svg+xml", "image/svg"]
  end

  # SVG only passes dimensions when image:allow_svg / mimes:svg / mimetypes allow it (#62716).
  defp allows_svg_for_dimensions?(field) do
    rules = Process.get({:laravex_field_rules, field}, [])

    Enum.any?(rules, fn rule ->
      case rule do
        "image:" <> opts ->
          opts
          |> String.split(",")
          |> Enum.map(&String.trim/1)
          |> Enum.any?(&(&1 == "allow_svg"))

        "mimes:" <> list ->
          list
          |> String.split(",")
          |> Enum.map(&String.trim/1)
          |> Enum.map(&String.downcase/1)
          |> Enum.member?("svg")

        "extensions:" <> list ->
          list
          |> String.split(",")
          |> Enum.map(&String.trim/1)
          |> Enum.map(&String.downcase/1)
          |> Enum.member?("svg")

        "mimetypes:" <> list ->
          list
          |> String.split(",")
          |> Enum.map(&String.trim/1)
          |> Enum.map(&String.downcase/1)
          |> Enum.any?(&(&1 in ["image/svg+xml", "image/svg"]))

        _ ->
          false
      end
    end)
  end

  defp parse_dimensions_spec(spec) do
    spec
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.flat_map(fn part ->
      case String.split(part, "=", parts: 2) do
        [key, val] ->
          key = String.downcase(String.trim(key))
          limit = String.to_integer(String.trim(val))
          dimension_keys(key, limit)

        _ ->
          []
      end
    end)
  end

  defp dimension_keys("width", n), do: [{:width, n}]
  defp dimension_keys("height", n), do: [{:height, n}]
  defp dimension_keys("min_width", n), do: [{:min_width, n}]
  defp dimension_keys("max_width", n), do: [{:max_width, n}]
  defp dimension_keys("min_height", n), do: [{:min_height, n}]
  defp dimension_keys("max_height", n), do: [{:max_height, n}]
  defp dimension_keys(_, _), do: []

  defp dimension_check(field, width, _height, :min_width, min) do
    if width >= min, do: [], else: ["The #{field} field has invalid image dimensions."]
  end

  defp dimension_check(field, width, _height, :max_width, max) do
    if width <= max, do: [], else: ["The #{field} field has invalid image dimensions."]
  end

  defp dimension_check(field, _width, height, :min_height, min) do
    if height >= min, do: [], else: ["The #{field} field has invalid image dimensions."]
  end

  defp dimension_check(field, _width, height, :max_height, max) do
    if height <= max, do: [], else: ["The #{field} field has invalid image dimensions."]
  end

  defp dimension_check(field, width, _height, :width, expected) do
    if width == expected, do: [], else: ["The #{field} field has invalid image dimensions."]
  end

  defp dimension_check(field, _width, height, :height, expected) do
    if height == expected, do: [], else: ["The #{field} field has invalid image dimensions."]
  end

  defp image_dimensions(%Laravex.Http.UploadedFile{} = file) do
    bytes = uploaded_file_bytes(file)

    cond do
      is_binary(bytes) and byte_size(bytes) >= 24 and png?(bytes) ->
        <<_::binary-size(16), w::32-big, h::32-big, _::binary>> = bytes
        {:ok, w, h}

      is_binary(bytes) and byte_size(bytes) >= 4 and jpeg?(bytes) ->
        jpeg_dimensions(bytes)

      true ->
        :error
    end
  end

  defp uploaded_file_bytes(%Laravex.Http.UploadedFile{contents: c}) when is_binary(c) and c != "",
    do: c

  defp uploaded_file_bytes(%Laravex.Http.UploadedFile{path: path}) when is_binary(path) do
    if File.exists?(path), do: File.read!(path), else: nil
  end

  defp uploaded_file_bytes(_), do: nil

  defp png?(<<137, 80, 78, 71, 13, 10, 26, 10, _::binary>>), do: true
  defp png?(_), do: false

  defp jpeg?(<<0xFF, 0xD8, _::binary>>), do: true
  defp jpeg?(_), do: false

  @jpeg_sof_markers [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF]

  defp jpeg_dimensions(bytes) do
    case bytes do
      <<0xFF, 0xD8, rest::binary>> -> scan_jpeg_sof(rest)
      _ -> :error
    end
  end

  defp scan_jpeg_sof(<<0xFF, 0xD9, _::binary>>), do: :error

  defp scan_jpeg_sof(<<0xFF, marker, rest::binary>>) when marker in @jpeg_sof_markers do
    case rest do
      <<_len::16-big, _precision, height::16-big, width::16-big, _::binary>> ->
        {:ok, width, height}

      _ ->
        :error
    end
  end

  defp scan_jpeg_sof(<<0xFF, _marker, rest::binary>>) do
    case rest do
      <<len::16-big, _::binary-size(len - 2), more::binary>> when len >= 2 ->
        scan_jpeg_sof(more)

      _ ->
        :error
    end
  end

  defp scan_jpeg_sof(_), do: :error

  # Fail when the value matches OR when the regex cannot be applied
  # (Laravel #62427 — preg_match false must not pass not_regex).
  defp not_regex_rule(_field, nil, _), do: []
  defp not_regex_rule(_field, "", _), do: []

  defp not_regex_rule(field, value, pattern) do
    value = to_string(value)

    case Regex.compile(pattern) do
      {:ok, re} ->
        if Regex.match?(re, value),
          do: ["The #{field} format is invalid."],
          else: []

      {:error, _} ->
        ["The #{field} format is invalid."]
    end
  rescue
    _ -> ["The #{field} format is invalid."]
  end

  defp mime_ext_rule(_field, nil, _), do: []
  defp mime_ext_rule(_field, "", _), do: []

  defp mime_ext_rule(field, %Laravex.Http.UploadedFile{} = file, list) do
    allowed =
      list |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.map(&String.downcase/1)

    ext = Laravex.Http.UploadedFile.extension(file)

    if ext in allowed,
      do: [],
      else: ["The #{field} field must be a file of type: #{Enum.join(allowed, ", ")}."]
  end

  defp mime_ext_rule(field, _, _), do: ["The #{field} field must be a file."]

  defp mimetype_rule(_field, nil, _), do: []
  defp mimetype_rule(_field, "", _), do: []

  defp mimetype_rule(field, %Laravex.Http.UploadedFile{} = file, list) do
    allowed =
      list |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.map(&String.downcase/1)

    type = String.downcase(to_string(file.content_type || ""))

    if type in allowed or
         Enum.any?(allowed, &String.starts_with?(type, String.trim_trailing(&1, "/*") <> "/")),
       do: [],
       else: ["The #{field} field must be a file of type: #{Enum.join(allowed, ", ")}."]
  end

  defp mimetype_rule(field, _, _), do: ["The #{field} field must be a file."]

  defp numeric?(value) when is_number(value), do: true

  defp numeric?(value) when is_binary(value) do
    value = String.trim(value)

    if exponent_out_of_range?(value) do
      false
    else
      case Float.parse(value) do
        {_, ""} -> true
        _ -> match?({_, ""}, Integer.parse(value))
      end
    end
  end

  defp numeric?(_), do: false

  defp decimal_rule(_field, value, _rest) when is_nil(value) or value == "", do: []

  defp decimal_rule(field, value, rest) do
    cond do
      not numeric?(value) ->
        ["The #{field} field must be a number."]

      is_nil(rest) or rest == "" ->
        []

      true ->
        case String.split(rest, ",") do
          [min_places] ->
            places = String.to_integer(String.trim(min_places))

            if decimal_places(value) == places,
              do: [],
              else: ["The #{field} field must have #{places} decimal places."]

          [min_places, max_places] ->
            min_p = String.to_integer(String.trim(min_places))
            max_p = String.to_integer(String.trim(max_places))
            places = decimal_places(value)

            if places >= min_p and places <= max_p,
              do: [],
              else: ["The #{field} field must have between #{min_p} and #{max_p} decimal places."]

          _ ->
            []
        end
    end
  end

  defp decimal_places(value) when is_integer(value), do: 0

  defp decimal_places(value) when is_float(value) do
    value
    |> :erlang.float_to_binary([{:decimals, 10}])
    |> String.trim_trailing("0")
    |> then(fn s ->
      case String.split(s, ".") do
        [_, frac] -> String.length(frac)
        _ -> 0
      end
    end)
  end

  defp decimal_places(value) when is_binary(value) do
    case String.split(String.trim(value), ".") do
      [_, frac] -> String.length(frac)
      _ -> 0
    end
  end

  defp multiple_of_rule(_field, value, _n) when is_nil(value) or value == "", do: []

  defp multiple_of_rule(field, value, n) do
    with true <- numeric?(value),
         {divisor, _} <- Float.parse(n),
         true <- divisor != 0 do
      num = to_number(value) * 1.0
      rem = :math.fmod(num, divisor)

      if abs(rem) < 1.0e-9 or abs(abs(rem) - abs(divisor)) < 1.0e-9,
        do: [],
        else: ["The #{field} field must be a multiple of #{n}."]
    else
      _ -> ["The #{field} field must be a multiple of #{n}."]
    end
  end

  defp to_number(value) when is_integer(value), do: value
  defp to_number(value) when is_float(value), do: value

  defp to_number(value) when is_binary(value) do
    value = String.trim(value)

    if exponent_out_of_range?(value) do
      :invalid
    else
      case Integer.parse(value) do
        {i, ""} ->
          i

        _ ->
          case Float.parse(value) do
            {f, ""} -> f
            _ -> :invalid
          end
      end
    end
  end

  defp to_number(_), do: :invalid

  # Reject extreme scientific-notation exponents (Laravel #62590 Brick Math parity).
  defp exponent_out_of_range?(value) when is_binary(value) do
    case Regex.run(~r/[eE]([+-]?\d+)\z/, value) do
      [_, exp] ->
        case Integer.parse(exp) do
          {n, ""} -> abs(n) > 1000
          _ -> true
        end

      _ ->
        false
    end
  end

  defp exponent_out_of_range?(_), do: false

  defp valid_url?(value) when is_binary(value) do
    uri = URI.parse(value)
    uri.scheme in ["http", "https"] and is_binary(uri.host) and uri.host != ""
  end

  defp valid_url?(_), do: false

  defp valid_uuid?(value) when is_binary(value) do
    Regex.match?(
      ~r/^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$/,
      value
    )
  end

  defp valid_uuid?(_), do: false

  defp date_compare_rule(_field, nil, _data, _other, _op), do: []
  defp date_compare_rule(_field, "", _data, _other, _op), do: []

  defp date_compare_rule(field, value, data, other, op) do
    left = parse_comparable_date(value)

    # Prefer field values when the other side is (or was) a wildcard field (#62928).
    right =
      cond do
        String.contains?(other, "*") ->
          parse_comparable_date(data_get(data, other))

        field_present?(data, other) ->
          parse_comparable_date(data_get(data, other))

        true ->
          parse_comparable_date(other)
      end

    # Non-date values fail comparison instead of raising (#62630).
    if is_nil(left) or is_nil(right) do
      date_compare_fail(field, other, op)
    else
      cmp = Date.compare(left, right)

      cond do
        op == :after and cmp == :gt -> []
        op == :before and cmp == :lt -> []
        op == :after_or_equal and cmp in [:gt, :eq] -> []
        op == :before_or_equal and cmp in [:lt, :eq] -> []
        true -> date_compare_fail(field, other, op)
      end
    end
  end

  defp date_compare_fail(field, other, :after),
    do: ["The #{field} field must be a date after #{other}."]

  defp date_compare_fail(field, other, :before),
    do: ["The #{field} field must be a date before #{other}."]

  defp date_compare_fail(field, other, :after_or_equal),
    do: ["The #{field} field must be a date after or equal to #{other}."]

  defp date_compare_fail(field, other, :before_or_equal),
    do: ["The #{field} field must be a date before or equal to #{other}."]

  defp conditional_accepted(field, value, data, rest, mode) do
    case String.split(rest, ",", parts: 2) do
      [other, expected] ->
        other_val = to_string(data_get(data, String.trim(other)) || "")

        if other_val == String.trim(expected) do
          case mode do
            :accepted ->
              if value in [true, 1, "1", "true", "yes", "on"],
                do: [],
                else: ["The #{field} must be accepted."]

            :declined ->
              if value in [false, 0, "0", "false", "no", "off"],
                do: [],
                else: ["The #{field} must be declined."]
          end
        else
          []
        end

      _ ->
        []
    end
  end

  defp distinct_rule(_field, value) when is_nil(value) or value == "", do: []

  defp distinct_rule(field, value) when is_list(value) do
    # MapSet scan — O(n) vs Enum.uniq length compare (Laravel #62593).
    {dup?, _} =
      Enum.reduce_while(value, {false, MapSet.new()}, fn item, {_, seen} ->
        key = distinct_key(item)

        if MapSet.member?(seen, key) do
          {:halt, {true, seen}}
        else
          {:cont, {false, MapSet.put(seen, key)}}
        end
      end)

    if dup?, do: ["The #{field} field has a duplicate value."], else: []
  end

  defp distinct_rule(_field, _), do: []

  defp distinct_key(v) when is_binary(v) or is_number(v) or is_atom(v) or is_boolean(v), do: v
  defp distinct_key(v), do: :erlang.phash2(v)

  defp parse_comparable_date(%Date{} = d), do: d
  defp parse_comparable_date(%DateTime{} = d), do: DateTime.to_date(d)
  defp parse_comparable_date(%NaiveDateTime{} = d), do: NaiveDateTime.to_date(d)

  defp parse_comparable_date(value) when is_binary(value) do
    cond do
      match?({:ok, _}, Date.from_iso8601(value)) ->
        elem(Date.from_iso8601(value), 1)

      match?({:ok, _, _}, DateTime.from_iso8601(value)) ->
        {:ok, dt, _} = DateTime.from_iso8601(value)
        DateTime.to_date(dt)

      Regex.match?(~r/^\d{4}-\d{2}-\d{2}/, value) ->
        case Date.from_iso8601(String.slice(value, 0, 10)) do
          {:ok, d} -> d
          _ -> nil
        end

      true ->
        nil
    end
  end

  defp parse_comparable_date(_), do: nil
end

defmodule Laravex.Http.FormRequest do
  @moduledoc """
  Base form request behaviour.

  Attach via route opts: `form_request: App.Http.Requests.StorePost`.

      def messages, do: %{"email.required" => "We need your :attribute"}
      def attributes, do: %{"email" => "email address"}

  Model helpers (Laravel #62523): `model/2`, `model_or_fail/2`, `models/2`.
  """

  @callback rules() :: map()
  @callback authorize(request :: map()) :: boolean()
  @callback messages() :: map()
  @callback attributes() :: map()
  @optional_callbacks messages: 0, attributes: 0

  defmacro __using__(_opts) do
    quote do
      @behaviour Laravex.Http.FormRequest

      def authorize(_request), do: true
      def messages, do: %{}
      def attributes, do: %{}

      def validate_request(request) do
        unless authorize(request),
          do: raise(Laravex.Http.HttpException, status: 403, message: "Forbidden")

        opts = [messages: messages(), attributes: attributes()]

        case Laravex.Validation.validate_request(request, rules(), opts) do
          {:ok, validated, request} ->
            request = %{request | validated: validated}
            Process.put(:laravex_request, request)
            {:ok, request}

          {:error, errors, request} ->
            {:error, errors, request}
        end
      end

      def model(key, model_class \\ nil, callback \\ nil) do
        Laravex.Http.FormRequest.model(current_request!(), key, model_class, callback)
      end

      def model_or_fail(key, model_class \\ nil, callback \\ nil) do
        Laravex.Http.FormRequest.model_or_fail(current_request!(), key, model_class, callback)
      end

      def models(key, model_class \\ nil, callback \\ nil) do
        Laravex.Http.FormRequest.models(current_request!(), key, model_class, callback)
      end

      defp current_request! do
        case Process.get(:laravex_request) do
          %{__struct__: Laravex.Http.Request} = req -> req
          %{} = req -> req
          _ -> raise "FormRequest model helpers require an active request"
        end
      end

      defoverridable authorize: 1, messages: 0, attributes: 0
    end
  end

  def resolve(request, form_mod) when is_atom(form_mod) do
    case form_mod.validate_request(request) do
      {:ok, request} ->
        request

      {:error, errors, request} ->
        if Laravex.Http.Request.wants_json?(request) or Laravex.Http.Request.ajax?(request) do
          raise Laravex.Validation.Failed, errors: errors, request: request
        else
          raise Laravex.Validation.Failed, errors: errors, request: request
        end
    end
  end

  @doc "Retrieve the model identified by the given input (Laravel `model`)."
  def model(request, key, model_class \\ nil, callback \\ nil)

  def model(request, key, model_class, callback) do
    {model_class, callback} = normalize_model_args(model_class, callback)

    case model_identifier(request, key) do
      nil ->
        nil

      id ->
        model_class = model_class || guess_model_class(key)
        query = new_model_query(model_class, callback)

        query
        |> Laravex.Database.Query.where("id", id)
        |> Laravex.Database.Query.first()
        |> case do
          nil -> nil
          row -> model_class.from_row(row)
        end
    end
  end

  @doc "Retrieve the model or raise ModelNotFound (Laravel `modelOrFail`)."
  def model_or_fail(request, key, model_class \\ nil, callback \\ nil)

  def model_or_fail(request, key, model_class, callback) do
    {model_class, callback} = normalize_model_args(model_class, callback)
    model_class = model_class || guess_model_class(key)

    case model(request, key, model_class, callback) do
      nil ->
        raise Laravex.Database.ModelNotFoundException,
          model: model_class,
          id: model_identifier(request, key)

      found ->
        found
    end
  end

  # Scalar identifier only — arrays must not become whereIn (#62576).
  defp model_identifier(request, key) do
    id = Laravex.Http.Request.input(request, key)

    cond do
      not filled_input?(request, key) -> nil
      is_list(id) or is_map(id) -> nil
      true -> id
    end
  end

  @doc "Retrieve many models for an array input (Laravel `models`)."
  def models(request, key, model_class \\ nil, callback \\ nil)

  def models(request, key, model_class, callback) do
    {model_class, callback} = normalize_model_args(model_class, callback)
    model_class = model_class || guess_model_class(key)
    ids = model_identifiers(request, key)
    query = new_model_query(model_class, callback)

    if ids == [] do
      []
    else
      query
      |> Laravex.Database.Query.where_in("id", ids)
      |> Laravex.Database.Query.get()
      |> Enum.map(&model_class.from_row/1)
    end
  end

  # Flatten array input; drop nested arrays (#62631).
  defp model_identifiers(request, key) do
    request
    |> Laravex.Http.Request.input(key, [])
    |> List.wrap()
    |> Enum.reject(&(is_list(&1) or is_map(&1)))
  end

  defp normalize_model_args(model_class, _callback) when is_function(model_class, 1),
    do: {nil, model_class}

  defp normalize_model_args(model_class, callback), do: {model_class, callback}

  defp filled_input?(request, key), do: Laravex.Http.Request.filled?(request, key)

  defp new_model_query(model_class, nil), do: model_class.query()

  defp new_model_query(model_class, callback) when is_function(callback, 1) do
    callback.(model_class.query())
  end

  defp guess_model_class(key) do
    name =
      key
      |> to_string()
      |> String.replace_suffix("_ids", "")
      |> String.replace_suffix("_id", "")
      |> singularize()
      |> Laravex.Support.Str.studly()

    candidates = [Module.concat([App, Models, name]), Module.concat([App, name])]

    Enum.find(candidates, fn mod ->
      match?({:module, ^mod}, Code.ensure_loaded(mod))
    end) ||
      raise ArgumentError,
            "Unable to guess model class for #{inspect(key)}; pass an explicit module"
  end

  defp singularize(word) do
    cond do
      String.ends_with?(word, "ies") ->
        String.replace_suffix(word, "ies", "y")

      String.ends_with?(word, "ses") ->
        String.replace_suffix(word, "ses", "s")

      String.ends_with?(word, "s") and not String.ends_with?(word, "ss") ->
        String.trim_trailing(word, "s")

      true ->
        word
    end
  end
end
