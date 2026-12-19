#Requires -Version 5.1
<#
.SYNOPSIS
  Despliega EntradasYa en un cluster de Kubernetes ya conectado (kubectl activo).

.DESCRIPTION
  1. Crea el namespace y PostgreSQL (con las 5 bases).
  2. Aplica las migraciones SQL del repositorio mediante un Job.
  3. Genera un Secret por servicio desde C:\secretos\<servicio>.env,
     reescribiendo hosts, credenciales y URLs para el cluster.
  4. Despliega los 7 backends y la web (Service LoadBalancer).

  No modifica los archivos .env de origen ni los incluye en el repositorio.

.EXAMPLE
  .\k8s\deploy.ps1
  .\k8s\deploy.ps1 -SecretDir 'C:\secretos' -Kubectl 'C:\Users\usuario93\bin\kubectl.exe'
#>
[CmdletBinding()]
param(
    [string]$Namespace = 'entradasya',
    [string]$SecretDir = 'C:\secretos',
    [string]$Kubectl = 'C:\Users\usuario93\bin\kubectl.exe',
    [string]$PostgresPassword
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

if (-not (Test-Path -LiteralPath $Kubectl)) {
    $cmd = Get-Command kubectl -ErrorAction SilentlyContinue
    if (-not $cmd) { throw "No se encontro kubectl. Instala kubectl o pasa -Kubectl <ruta>." }
    $Kubectl = $cmd.Source
}

function Invoke-Kubectl {
    param([string[]]$KubectlArgs)
    & $Kubectl @KubectlArgs
    if ($LASTEXITCODE -ne 0) {
        throw "kubectl fallo: kubectl $($KubectlArgs -join ' ')"
    }
}

function Read-EnvFile {
    param([string]$Path)
    $result = [ordered]@{}
    foreach ($raw in (Get-Content -LiteralPath $Path)) {
        $line = $raw.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        $idx = $line.IndexOf('=')
        if ($idx -lt 1) { continue }
        $key = $line.Substring(0, $idx).Trim()
        $value = $line.Substring($idx + 1).Trim()
        if ($value.Length -ge 2) {
            $first = $value[0]
            $last = $value[$value.Length - 1]
            if (($first -eq '"' -and $last -eq '"') -or ($first -eq "'" -and $last -eq "'")) {
                $value = $value.Substring(1, $value.Length - 2)
            }
        }
        $result[$key] = $value
    }
    return $result
}

function New-RandomPassword {
    param([int]$Length = 40)
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $bytes = New-Object byte[] $Length
    $rng.GetBytes($bytes)
    $out = New-Object System.Text.StringBuilder
    foreach ($b in $bytes) { [void]$out.Append($chars[$b % $chars.Length]) }
    return $out.ToString()
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Content)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $enc)
}

function New-SecretYaml {
    param([string]$Name, [string]$KubeNamespace, [System.Collections.IDictionary]$Data)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('apiVersion: v1')
    [void]$sb.AppendLine('kind: Secret')
    [void]$sb.AppendLine('metadata:')
    [void]$sb.AppendLine("  name: $Name")
    [void]$sb.AppendLine("  namespace: $KubeNamespace")
    [void]$sb.AppendLine('type: Opaque')
    [void]$sb.AppendLine('stringData:')
    foreach ($key in $Data.Keys) {
        $json = ConvertTo-Json -InputObject ([string]$Data[$key]) -Compress
        [void]$sb.AppendLine("  ${key}: $json")
    }
    return $sb.ToString()
}

$services = @('auth', 'events', 'orders', 'payments', 'tickets', 'notifications', 'checkin')

# Puerto local -> nombre del Service de Kubernetes. Los Services se llaman
# igual que los contenedores de compose para que el nginx de web los resuelva.
$portToService = @{
    '3001' = 'entradasya-auth'
    '3002' = 'entradasya-events'
    '3003' = 'entradasya-orders'
    '3004' = 'entradasya-payments'
    '3005' = 'entradasya-tickets'
    '3006' = 'entradasya-notifications'
    '3007' = 'entradasya-checkin'
}

$migrations = [ordered]@{
    'auth'    = 'auth\db\migrations\202611180001_init.sql'
    'events'  = 'events\db\migrations\202611180001_init.sql'
    'orders'  = 'orders\db\migrations\202611180001_init.sql'
    'payments' = 'payments\db\migrations\202611180001_init.sql'
    'tickets' = 'tickets\db\migrations\202611180001_init.sql'
    'checkin' = 'checkin\db\migrations\202611180001_init.sql'
}

$deployments = @(
    'entradasya-auth', 'entradasya-events', 'entradasya-orders', 'entradasya-payments',
    'entradasya-tickets', 'entradasya-notifications', 'entradasya-checkin', 'entradasya-web'
)

Write-Host '== Verificando conexion con el cluster =='
& $Kubectl cluster-info | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'kubectl no puede conectar al cluster. Ejecuta antes: aws eks update-kubeconfig --name entradasya-demo --region us-east-2' }

$tmp = Join-Path $env:TEMP 'entradasya-k8s'
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

Write-Host '== Namespace =='
Invoke-Kubectl -KubectlArgs @('apply', '-f', (Join-Path $PSScriptRoot '00-namespace.yaml'))
Invoke-Kubectl -KubectlArgs @('apply', '-f', (Join-Path $PSScriptRoot '01-postgres-init.yaml'))

Write-Host '== Secreto de PostgreSQL =='
$previousEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$existing = & $Kubectl -n $Namespace get secret postgres-credentials -o 'jsonpath={.data.POSTGRES_PASSWORD}' 2>$null
$existingCode = $LASTEXITCODE
$ErrorActionPreference = $previousEap
if ($existingCode -eq 0 -and $existing) {
    $password = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String((($existing | Out-String).Trim())))
    Write-Host '  reutilizando la contrasena del secreto existente'
} elseif ($PostgresPassword) {
    $password = $PostgresPassword
} else {
    $password = New-RandomPassword
}
$pgSecret = @"
apiVersion: v1
kind: Secret
metadata:
  name: postgres-credentials
  namespace: $Namespace
type: Opaque
stringData:
  POSTGRES_PASSWORD: $(ConvertTo-Json -InputObject $password -Compress)
"@
Write-Utf8NoBom (Join-Path $tmp 'postgres-secret.yaml') $pgSecret
Invoke-Kubectl -KubectlArgs @('apply', '-f', (Join-Path $tmp 'postgres-secret.yaml'))

Write-Host '== PostgreSQL =='
Invoke-Kubectl -KubectlArgs @('apply', '-f', (Join-Path $PSScriptRoot '02-postgres.yaml'))
Invoke-Kubectl -KubectlArgs @('-n', $Namespace, 'rollout', 'status', 'deployment/postgres', '--timeout=300s')

Write-Host '== Migraciones SQL =='
$cmDelete = @('-n', $Namespace, 'delete', 'configmap', 'db-migrations', '--ignore-not-found')
& $Kubectl @cmDelete | Out-Null
$cmArgs = @('-n', $Namespace, 'create', 'configmap', 'db-migrations')
foreach ($key in $migrations.Keys) {
    $sqlPath = Join-Path $root $migrations[$key]
    if (-not (Test-Path -LiteralPath $sqlPath)) { throw "No existe la migracion $sqlPath" }
    $cmArgs += "--from-file=$key.sql=$sqlPath"
}
Invoke-Kubectl -KubectlArgs $cmArgs
& $Kubectl -n $Namespace delete job db-migrate --ignore-not-found | Out-Null
Invoke-Kubectl -KubectlArgs @('apply', '-f', (Join-Path $PSScriptRoot '03-migrations-job.yaml'))
Invoke-Kubectl -KubectlArgs @('-n', $Namespace, 'wait', '--for=condition=complete', 'job/db-migrate', '--timeout=300s')

Write-Host '== Secretos por servicio =='
foreach ($svc in $services) {
    $envPath = Join-Path $SecretDir "$svc.env"
    if (-not (Test-Path -LiteralPath $envPath)) { throw "Falta el archivo de entorno $envPath" }
    $data = Read-EnvFile -Path $envPath
    foreach ($key in @($data.Keys)) {
        $value = [string]$data[$key]

        if ($key -eq 'DATABASE_URL') {
            if ($value -match '^(?<scheme>[a-zA-Z][a-zA-Z0-9+.-]*)://(?:[^@/]+@)?(?<host>[^/:?]+)(?::\d+)?/(?<db>[^?]+)(?<rest>\?.*)?$') {
                $scheme = $Matches['scheme']
                $db = $Matches['db']
                $rest = $Matches['rest']
                $value = "${scheme}://postgres:${password}@postgres:5432/${db}${rest}"
            }
        }

        if ($key -eq 'DB_HOST') { $value = 'postgres' }
        if ($key -eq 'DB_PORT') { $value = '5432' }
        if ($key -eq 'DB_USER') { $value = 'postgres' }
        if ($key -eq 'DB_PASSWORD') { $value = $password }
        if ($key -eq 'CORS_ORIGIN') { $value = '*' }

        foreach ($port in $portToService.Keys) {
            $svcName = $portToService[$port]
            $value = $value -replace "(?i)localhost:${port}", "${svcName}:${port}"
            $value = $value -replace "(?i)127\.0\.0\.1:${port}", "${svcName}:${port}"
        }

        $data[$key] = $value
    }

    $yaml = New-SecretYaml -Name "entradasya-$svc-env" -KubeNamespace $Namespace -Data $data
    $secretFile = Join-Path $tmp "secret-$svc.yaml"
    Write-Utf8NoBom $secretFile $yaml
    Invoke-Kubectl -KubectlArgs @('apply', '-f', $secretFile)
    Write-Host "  entradasya-$svc-env listo"
}

Write-Host '== Aplicaciones =='
$appFiles = @(
    '10-auth.yaml', '11-events.yaml', '12-orders.yaml', '13-payments.yaml',
    '14-tickets.yaml', '15-notifications.yaml', '16-checkin.yaml',
    '20-web-nginx.yaml', '21-web.yaml'
)
foreach ($file in $appFiles) {
    Invoke-Kubectl -KubectlArgs @('apply', '-f', (Join-Path $PSScriptRoot $file))
}

foreach ($deployment in $deployments) {
    Write-Host "  esperando deployment/$deployment"
    Invoke-Kubectl -KubectlArgs @('-n', $Namespace, 'rollout', 'status', "deployment/$deployment", '--timeout=420s')
}

Write-Host '== Esperando la IP publica del LoadBalancer (puede tardar 2-5 min) =='
$address = ''
for ($i = 0; $i -lt 60; $i++) {
    $ErrorActionPreference = 'Continue'
    $hostName = (& $Kubectl -n $Namespace get service entradasya-web -o 'jsonpath={.status.loadBalancer.ingress[0].hostname}' 2>$null | Out-String).Trim()
    $ip = (& $Kubectl -n $Namespace get service entradasya-web -o 'jsonpath={.status.loadBalancer.ingress[0].ip}' 2>$null | Out-String).Trim()
    $ErrorActionPreference = 'Stop'
    if ($hostName) { $address = $hostName; break }
    if ($ip) { $address = $ip; break }
    Start-Sleep -Seconds 10
}

if ($address) {
    Write-Host ''
    Write-Host "Aplicacion disponible en: http://$address"
    Write-Host 'La propagacion DNS del balanceador puede tardar unos minutos.'
} else {
    Write-Host 'El LoadBalancer sigue pendiente. Consulta:'
    Write-Host "  & '$Kubectl' -n $Namespace get service entradasya-web"
}
