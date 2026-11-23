defmodule ReportesCm.Vault do
  @moduledoc """
  Cifrado AES-256-GCM para las llaves de cada organización (lo usa AshCloak).

  La llave maestra sale de `config :reportes_cm, ReportesCm.Vault, key: <base64 de 32 bytes>`.
  """

  @aad "reportes_cm"

  def encrypt!(plaintext) when is_binary(plaintext) do
    iv = :crypto.strong_rand_bytes(12)
    {ct, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key(), iv, plaintext, @aad, true)
    iv <> tag <> ct
  end

  def decrypt!(<<iv::binary-12, tag::binary-16, ct::binary>>) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key(), iv, ct, @aad, tag, false) do
      plain when is_binary(plain) -> plain
      :error -> raise "ReportesCm.Vault: no se pudo descifrar (¿cambió la llave maestra?)"
    end
  end

  defp key do
    :reportes_cm
    |> Application.fetch_env!(__MODULE__)
    |> Keyword.fetch!(:key)
    |> Base.decode64!()
  end
end
