defmodule Laravex.Encryption.Crypt do
  @moduledoc """
  APP_KEY based encrypt/decrypt (AES-256-GCM).

  Decryption tries the current key then `APP_PREVIOUS_KEYS` / `app.previous_keys`,
  validating the AEAD tag across every key before accepting plaintext (#62628).
  """

  def encrypt(value) when is_binary(value) do
    key = current_key()
    iv = :crypto.strong_rand_bytes(12)
    {cipher, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, value, "", 16, true)
    Base.encode64(iv <> tag <> cipher)
  end

  def decrypt(payload) when is_binary(payload) do
    raw = Base.decode64!(payload)
    <<iv::binary-size(12), tag::binary-size(16), cipher::binary>> = raw

    case Enum.find_value(all_keys(), fn key ->
           try_decrypt(key, iv, tag, cipher)
         end) do
      nil -> raise ArgumentError, "The MAC is invalid."
      plain -> plain
    end
  end

  defp try_decrypt(key, iv, tag, cipher) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, cipher, "", tag, false) do
      plain when is_binary(plain) -> plain
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp current_key, do: normalize_key(app_key_raw())

  defp all_keys do
    previous =
      Laravex.Config.Repository.get("app.previous_keys") ||
        Laravex.Env.get("APP_PREVIOUS_KEYS", "")

    previous_list =
      cond do
        is_list(previous) -> Enum.map(previous, &to_string/1)
        is_binary(previous) and previous != "" -> String.split(previous, ",", trim: true)
        true -> []
      end

    [app_key_raw() | previous_list]
    |> Enum.map(&normalize_key/1)
    |> Enum.uniq()
  end

  defp app_key_raw do
    Laravex.Config.Repository.get("app.key") ||
      Laravex.Env.get("APP_KEY") ||
      "base64:laravex-dev-key-32bytes!!"
  end

  defp normalize_key(app_key) do
    app_key
    |> to_string()
    |> String.replace_prefix("base64:", "")
    |> then(fn k ->
      case Base.decode64(k) do
        {:ok, bin} when byte_size(bin) >= 32 -> binary_part(bin, 0, 32)
        _ -> :crypto.hash(:sha256, k)
      end
    end)
  end
end
