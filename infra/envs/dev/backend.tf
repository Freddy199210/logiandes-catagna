# Estado remoto en S3 con bloqueo nativo (use_lockfile) y cifrado del estado en reposo (OpenTofu).
# No contiene credenciales: AWS se autentica con el perfil o las variables de entorno del operador,
# y la frase de cifrado llega por TF_VAR_state_passphrase. El bucket lo crea infra/bootstrap.
terraform {
  backend "s3" {
    bucket       = var.bucket_estado # evaluación temprana de variables (OpenTofu >= 1.8)
    key          = "dev/infra.tfstate"
    region       = var.region
    encrypt      = true # cifrado del lado del servidor (SSE) del objeto en S3
    use_lockfile = true # bloqueo del estado mediante un archivo .tflock en el mismo bucket
  }

  encryption {
    key_provider "pbkdf2" "clave" {
      passphrase = var.state_passphrase
    }

    method "aes_gcm" "cifrado" {
      keys = key_provider.pbkdf2.clave
    }

    state {
      method   = method.aes_gcm.cifrado
      enforced = true # rechaza escribir el estado sin cifrar
    }

    plan {
      method   = method.aes_gcm.cifrado
      enforced = true
    }
  }
}
