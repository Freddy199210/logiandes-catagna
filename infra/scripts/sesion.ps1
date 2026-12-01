<#
  Prepara la sesión de trabajo con OpenTofu (dot-source):  . .\infra\scripts\sesion.ps1
  - Usa la sesión de "aws login" del perfil por defecto (credenciales temporales que se renuevan solas);
    no se exportan claves de acceso a variables de entorno ni a archivos.
  - Carga la frase de cifrado del estado desde fuera del repositorio.
  Requisito previo, una vez por jornada:  aws login --region us-east-2
#>
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
Remove-Item Env:AWS_ACCESS_KEY_ID, Env:AWS_SECRET_ACCESS_KEY, Env:AWS_SESSION_TOKEN -ErrorAction SilentlyContinue
$env:AWS_REGION = "us-east-2"
$env:TF_VAR_state_passphrase = (Get-Content "$HOME\.logiandes\estado.passphrase" -Raw).Trim()
$cuenta = aws sts get-caller-identity --query Account --output text
Write-Host "Sesion lista: cuenta $cuenta, region $env:AWS_REGION."
