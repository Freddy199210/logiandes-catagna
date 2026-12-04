# Política de Vault para KES (AppRole "kes"). Mínimo privilegio:
#  - KV v1 en kv/kes/*: KES guarda allí las claves KMS (clave-documentos, clave-respaldos, ...)
#  - transit/kes-raiz: KES cifra cada clave KMS con esta clave antes de guardarla en el KV, de modo
#    que el KV nunca contiene claves en claro. KES no puede exportar ni rotar kes-raiz.
path "kv/kes/*" {
  capabilities = ["create", "read", "delete", "list"]
}

path "transit/encrypt/kes-raiz" {
  capabilities = ["update"]
}

path "transit/decrypt/kes-raiz" {
  capabilities = ["update"]
}
