defmodule Tests.Unit.Encryption.EncrypterTest do
  use ExUnit.Case, async: true

  alias Laravex.Encryption.Crypt

  test "encrypt and decrypt round-trip" do
    cipher = Crypt.encrypt("secret")
    assert Crypt.decrypt(cipher) == "secret"
  end
end
