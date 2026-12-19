#Requires -Version 5.1
<#
.SYNOPSIS
  Elimina EntradasYa del cluster y, opcionalmente, el cluster EKS completo.

.DESCRIPTION
  Orden recomendado para la demo de 30 minutos:
    1. Borra el namespace: elimina pods, Services y el LoadBalancer (deja de costar).
    2. Borra el cluster EKS: elimina nodegroup, VPC, NAT/IGW, roles IAM y CFN stacks.

  Si solo quieres borrar la aplicacion (y mantener el cluster), usa -SkipCluster.

.EXAMPLE
  .\k8s\destroy.ps1
  .\k8s\destroy.ps1 -SkipCluster
#>
[CmdletBinding()]
param(
    [string]$Namespace = 'entradasya',
    [string]$ClusterName = 'entradasya-demo',
    [string]$Region = 'us-east-2',
    [string]$Kubectl = 'C:\Users\usuario93\bin\kubectl.exe',
    [string]$Eksctl = 'C:\Users\usuario93\bin\eksctl.exe',
    [switch]$SkipCluster
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $Kubectl)) {
    $cmd = Get-Command kubectl -ErrorAction SilentlyContinue
    if (-not $cmd) { throw 'No se encontro kubectl.' }
    $Kubectl = $cmd.Source
}

Write-Host '== Eliminando namespace entradasya (incluye LoadBalancer) =='
& $Kubectl delete namespace $Namespace --ignore-not-found --wait=true --timeout=600s
if ($LASTEXITCODE -ne 0) {
    Write-Warning 'El namespace no termino de borrarse. Revisa: kubectl -n entradasya get all'
}

if ($SkipCluster) {
    Write-Host 'Cluster conservado (-SkipCluster).'
    exit 0
}

if (-not (Test-Path -LiteralPath $Eksctl)) {
    $cmd = Get-Command eksctl -ErrorAction SilentlyContinue
    if (-not $cmd) { throw 'No se encontro eksctl.' }
    $Eksctl = $cmd.Source
}

Write-Host "== Eliminando cluster EKS $ClusterName en $Region =="
& $Eksctl delete cluster --name $ClusterName --region $Region --wait
if ($LASTEXITCODE -ne 0) {
    throw "eksctl delete cluster fallo. Revisa la consola de CloudFormation en $Region."
}

Write-Host 'Listo. Verifica que no queden recursos en la consola de AWS (EC2, ELB, CloudFormation).'
