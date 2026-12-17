# Resumen técnico del laboratorio EntradasYa

## Docker, Docker Hub, Cosign, digest SHA256 y verificación de microservicios

**Fecha:** 13 de diciembre de 2026\
**Proyecto:** EntradasYa\
**Entorno observado:** Windows 10 LTSC 2019, PowerShell, Docker
Toolbox/Boot2Docker, VirtualBox 6.1.50, Docker Engine 19.03.12 y Cosign
v3.1.6.

------------------------------------------------------------------------

## 1. Contexto y objetivos

EntradasYa está compuesto por siete microservicios backend y una
aplicación web. El trabajo documentado en este chat tuvo como objetivos:

1.  Construir las imágenes Docker de los ocho componentes.
2.  Publicarlas en Docker Hub bajo el namespace `szubelza93`.
3.  Obtener el digest SHA256 de cada imagen publicada.
4.  Firmar los digest con Cosign y una clave privada.
5.  Verificar las firmas con la clave pública correspondiente.
6.  Comprobar el estado de los contenedores y la conectividad desde
    Windows.
7.  Preparar un despliegue seguro que verifique la firma antes de
    ejecutar la imagen.

### 1.1. Componentes y puertos

  Componente        Puerto publicado Ruta de salud documentada
  --------------- ------------------ ---------------------------
  Auth                          3001 `/health`
  Events                        3002 `/api/events/health`
  Orders                        3003 `/health`
  Payments                      3004 `/health`
  Tickets                       3005 `/health`
  Notifications                 3006 `/health`
  Checkin                       3007 `/health`
  Web                      5173 → 80 `/`

### 1.2. Entorno técnico

  Elemento              Valor observado
  --------------------- ------------------------------------------------
  Host                  Windows 10 LTSC 2019
  Virtualización        VirtualBox 6.1.50
  VM Docker             Boot2Docker `default`
  IP de VM observada    `192.168.99.101`
  Docker Client         19.03.1
  Docker Engine         19.03.12
  API Docker            1.40
  Servidor              Linux/amd64
  Cosign                v3.1.6
  Imagen base de Auth   `node:22.23.2-bullseye-slim` fijada por digest

------------------------------------------------------------------------

## 2. Arquitectura del laboratorio

Docker Engine no se ejecuta directamente en Windows: se ejecuta dentro
de la VM Boot2Docker. PowerShell usa el cliente Docker para comunicarse
con esa VM.

``` mermaid
flowchart TB
    PC["Windows 10 / PowerShell"]
    VM["Boot2Docker default<br/>192.168.99.101"]
    ENGINE["Docker Engine 19.03.12"]
    HUB["Docker Hub<br/>szubelza93"]
    COSIGN["Cosign 3.1.6"]
    PRIV["cosign.key<br/>Clave privada"]
    PUB["cosign.pub<br/>Clave pública"]
    SERVICES["Auth · Events · Orders · Payments<br/>Tickets · Notifications · Checkin · Web"]

    PC --> VM --> ENGINE
    ENGINE <-->|push / pull| HUB
    COSIGN -->|firma por digest| HUB
    PRIV --> COSIGN
    PUB -->|verify| COSIGN
    ENGINE --> SERVICES
```

### 2.1. Iniciar Docker Toolbox

``` powershell
docker-up
```

Inicia o prepara la máquina virtual Docker y configura el entorno de
conexión del cliente. En el chat, después de ejecutarlo se mostró el
cliente Docker 19.03.1 y el servidor 19.03.12.

### 2.2. Consultar versiones y configuración

``` powershell
docker version
docker info
docker images
```

  -----------------------------------------------------------------------
  Comando                             Función
  ----------------------------------- -----------------------------------
  `docker version`                    Muestra las versiones del cliente y
                                      del servidor Docker.

  `docker info`                       Muestra la configuración y los
                                      recursos del daemon.

  `docker images`                     Lista las imágenes disponibles en
                                      el daemon conectado.
  -----------------------------------------------------------------------

Para consultar los datos de registry/usuario que Docker exponga:

``` powershell
docker info | Select-String -Pattern "Username|Registry"
```

La salida depende de la versión y configuración. Para comprobar
autenticación, la prueba explícita es `docker login`.

### 2.3. Obtener la IP de la VM

``` powershell
docker-machine ip default
```

En el laboratorio se había observado `192.168.99.101`. Conviene
consultar la IP cada vez que se inicia la VM, en lugar de asumir que
siempre será la misma.

**Por qué no `localhost`:** desde PowerShell, `localhost` apunta al
Windows anfitrión. Los puertos publicados por el Docker Engine de
Boot2Docker se acceden mediante la IP de la VM.

------------------------------------------------------------------------

## 3. Construcción de imágenes Docker

### 3.1. Inspeccionar las imágenes base de Auth

``` powershell
Select-String -Path .\auth\Dockerfile -Pattern '^FROM'
```

Se observó:

``` dockerfile
FROM node:22.23.2-bullseye-slim@sha256:5736e7ef1f3f2109be7ef8aea0cbdf931804aee9a18c6760507b8ded078b25a9 AS build
FROM build AS runtime
FROM node:22.23.2-bullseye-slim@sha256:5736e7ef1f3f2109be7ef8aea0cbdf931804aee9a18c6760507b8ded078b25a9 AS production
```

El Dockerfile usa una imagen base fijada por digest. Así la referencia
base no depende exclusivamente de una etiqueta mutable.

### 3.2. Construir Auth

Desde la raíz del repositorio:

``` powershell
docker build --target production -t entradasya-auth:1.0 .\auth
```

  -----------------------------------------------------------------------
  Parte                               Significado
  ----------------------------------- -----------------------------------
  `docker build`                      Construye la imagen desde un
                                      Dockerfile.

  `--target production`               Selecciona la etapa `production`
                                      del Dockerfile multietapa.

  `-t entradasya-auth:1.0`            Asigna nombre y etiqueta local.

  `.\auth`                            Define el contexto de construcción.
  -----------------------------------------------------------------------

Resultado registrado: `Successfully built 2c704a8b1d19` y
`Successfully tagged entradasya-auth:1.0`.

**Incidencia:** el comando falló al ejecutarse desde `C:\secretos`,
porque allí no existía `.\auth`. Se corrigió regresando a la raíz del
proyecto:

``` powershell
Set-Location "C:\Users\usuario93\Downloads\EntradasYa-main-wil (1)\EntradasYa-main"
```

No copiar el carácter `>` del prompt al escribir una ruta. El prompt es
parte de la consola, no de la ruta.

------------------------------------------------------------------------

## 4. Instalación y configuración de Cosign

### 4.1. Descargar Cosign

``` powershell
New-Item -ItemType Directory -Force C:\cosign | Out-Null

Invoke-WebRequest `
  -Uri "https://github.com/sigstore/cosign/releases/latest/download/cosign-windows-amd64.exe" `
  -OutFile C:\cosign\cosign.exe
```

Crea `C:\cosign` y descarga el ejecutable de Windows AMD64.

### 4.2. Añadir Cosign al PATH de la sesión

``` powershell
$env:Path += ";C:\cosign"
cosign version
```

Se observó `GitVersion: v3.1.6`.

Este cambio solo dura mientras esté abierta esa ventana de PowerShell.
Para añadir la ruta al PATH de usuario de forma persistente:

``` powershell
$userPath = [Environment]::GetEnvironmentVariable("Path", "User")

if (($userPath -split ';') -notcontains 'C:\cosign') {
    [Environment]::SetEnvironmentVariable(
        "Path",
        "$userPath;C:\cosign".Trim(';'),
        "User"
    )
}
```

Cerrar y abrir PowerShell, y verificar:

``` powershell
cosign version
```

**Incidencia:** una ventana nueva no reconoció `cosign` porque
`C:\cosign` se había agregado solo al PATH de la sesión anterior. Se
debe usar `cosign version`, sin guion.

------------------------------------------------------------------------

## 5. Claves criptográficas

### 5.1. Ubicación y significado

Las claves se guardaron fuera del repositorio:

``` text
C:\secretos\cosign.key
C:\secretos\cosign.pub
```

-   `cosign.key`: clave privada usada para firmar. Debe mantenerse
    secreta.
-   `cosign.pub`: clave pública usada para verificar. Se puede
    distribuir a los verificadores.

### 5.2. Generar el par

``` powershell
New-Item -ItemType Directory -Force C:\secretos | Out-Null
Set-Location C:\secretos
cosign generate-key-pair
```

Cosign pide dos veces una contraseña para cifrar la clave privada.

Comprobar existencia sin mostrar el contenido:

``` powershell
Test-Path C:\secretos\cosign.key
Test-Path C:\secretos\cosign.pub
Get-ChildItem C:\secretos\cosign*
```

### 5.3. Respaldar antes de regenerar

En el chat se apartaron claves anteriores y se generó un nuevo par:

``` powershell
$fecha = Get-Date -Format "yyyyMMdd-HHmmss"

Move-Item C:\secretos\cosign.key "C:\secretos\cosign.key-anterior-$fecha"
Move-Item C:\secretos\cosign.pub "C:\secretos\cosign.pub-anterior-$fecha"

cosign generate-key-pair
```

**Advertencia:** una clave pública nueva no verifica firmas realizadas
con una clave privada anterior. Hay que conservar la clave pública
correspondiente a cada conjunto de imágenes firmado. No regenerar claves
repetidamente sin necesidad, respaldo y registro de qué clave firmó qué
digest.

### 5.4. Contraseña de Cosign

Comprobar si la variable de entorno está definida:

``` powershell
if (Test-Path Env:COSIGN_PASSWORD) {
    Write-Host "COSIGN_PASSWORD ESTA CONFIGURADA"
} else {
    Write-Host "COSIGN_PASSWORD NO ESTA CONFIGURADA"
}
```

Eliminarla de la sesión:

``` powershell
Remove-Item Env:COSIGN_PASSWORD -ErrorAction SilentlyContinue
Test-Path Env:COSIGN_PASSWORD
```

Para introducirla de forma oculta y utilizarla durante una firma:

``` powershell
$secure = Read-Host "Introduce la contraseña del cosign.key" -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)

try {
    $env:COSIGN_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    cosign sign --key C:\secretos\cosign.key --yes $ref
    $signExit = $LASTEXITCODE
    Write-Host "Codigo de salida: $signExit"
}
finally {
    Remove-Item Env:COSIGN_PASSWORD -ErrorAction SilentlyContinue
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
}
```

La contraseña no debe escribirse literalmente en scripts ni en el
historial. La variable de entorno es temporal, pero puede ser accesible
a procesos con permisos suficientes; para producción se recomienda un
gestor de secretos o un servicio de gestión de claves.

**Incidencia:** apareció `decrypt: encrypted: decryption failed` cuando
la contraseña no correspondía a la clave privada actual. Al introducir
la contraseña correcta, la firma finalizó con código `0`.

------------------------------------------------------------------------

## 6. Docker Hub: autenticación y publicación

### 6.1. Namespace y repositorios

Namespace utilizado:

``` text
szubelza93
```

Repositorio de cuenta:

<https://hub.docker.com/repositories/szubelza93>

En la captura compartida se vieron estos ocho repositorios:

  Repositorio
  ---------------------------------------
  `szubelza93/entradasya-auth`
  `szubelza93/entradasya-events`
  `szubelza93/entradasya-orders`
  `szubelza93/entradasya-payments`
  `szubelza93/entradasya-tickets`
  `szubelza93/entradasya-notifications`
  `szubelza93/entradasya-checkin`
  `szubelza93/entradasya-web`

### 6.2. Autenticarse

``` powershell
docker login --username szubelza93
```

La autenticación satisfactoria muestra `Login Succeeded`. Si se solicita
credencial, es preferible utilizar un Personal Access Token de Docker
Hub.

Consultar la información de usuario/registry que muestre el cliente:

``` powershell
docker info | Select-String -Pattern "Username|Registry"
```

Un `docker pull` de una imagen pública no demuestra autenticación,
porque puede hacerse de forma anónima.

### 6.3. Etiquetar y publicar Auth

``` powershell
$u = "szubelza93"

docker tag entradasya-auth:1.0 ${u}/entradasya-auth:1.0
docker push ${u}/entradasya-auth:1.0
```

`docker tag` asigna a la imagen local un nombre que incluye el namespace
y repositorio de Docker Hub. `docker push` publica las capas y el
manifiesto en el registry.

Resultado observado durante el push:

``` text
1.0: digest: sha256:0ed0c6663aa6e0b241b468df57ca963eea25a06b9578b725ba48da6d1f6413ff size: 1786
```

**Incidencia:** se intentó usar `${u}` antes de asignarle valor y se
produjo `invalid reference format`. Se solucionó definiendo primero
`$u = "szubelza93"`.

### 6.4. Obtener y guardar el digest

``` powershell
$ref = docker inspect --format '{{index .RepoDigests 0}}' ${u}/entradasya-auth:1.0
$ref
$ref | Set-Content C:\secretos\digest-auth.txt
```

Resultado observado:

``` text
szubelza93/entradasya-auth@sha256:0ed0c6663aa6e0b241b468df57ca963eea25a06b9578b725ba48da6d1f6413ff
```

Un digest identifica el manifiesto concreto publicado. Una etiqueta como
`:1.0` puede cambiar de destino; el digest permite fijar una versión
específica.

------------------------------------------------------------------------

## 7. Automatización para ocho imágenes

El usuario indicó que ejecutó un script `C:\secretos\build-sign.ps1` y
que con él publicó y firmó los ocho componentes. El contenido completo
del script no se reprodujo en el chat; por ello, se describen solo las
operaciones que se observaron.

### 7.1. Comprobar archivos y script

``` powershell
Test-Path C:\secretos\build-sign.ps1
Test-Path C:\secretos\cosign.pub
Test-Path C:\secretos\cosign.key
```

Los tres devolvieron `True`.

### 7.2. Inspeccionar las líneas relevantes del script

``` powershell
Select-String -Path C:\secretos\build-sign.ps1 -Pattern 'Read-Host|COSIGN_PASSWORD|cosign|generate-key-pair|sign|verify'
```

Se observaron líneas equivalentes a:

``` powershell
if (-not $env:COSIGN_PASSWORD) {
  $env:COSIGN_PASSWORD = Read-Host "Contrasena de cosign.key"
}

cosign sign --key C:\secretos\cosign.key --allow-insecure-registry --yes $refWin
cosign verify --key C:\secretos\cosign.pub --allow-insecure-registry $refWin | Out-Null
```

El script solicita contraseña cuando no existe `COSIGN_PASSWORD`, firma
y verifica. La opción `--allow-insecure-registry` corresponde a
registries HTTP; no debe utilizarse indiscriminadamente con Docker Hub,
que utiliza HTTPS.

### 7.3. Archivos de digest

El usuario confirmó la existencia de:

``` text
C:\secretos\digest-auth.txt
C:\secretos\digest-checkin.txt
C:\secretos\digest-events.txt
C:\secretos\digest-notifications.txt
C:\secretos\digest-orders.txt
C:\secretos\digest-payments.txt
C:\secretos\digest-tickets.txt
C:\secretos\digest-web.txt
C:\secretos\digests-dockerhub.txt
```

Listarlos:

``` powershell
Get-ChildItem C:\secretos -File |
    Where-Object { $_.Name -match 'digest' } |
    Select-Object Name, Length
```

Ver todos los digest:

``` powershell
Get-Content C:\secretos\digests-dockerhub.txt
```

Ver cada archivo individual:

``` powershell
Get-ChildItem C:\secretos\digest-*.txt |
    ForEach-Object {
        Write-Host "`nSERVICIO: $($_.BaseName)" -ForegroundColor Cyan
        Get-Content $_.FullName
    }
```

El usuario informó que el archivo `reporte-verificacion.csv` indicaba
`VERIFICADA` para los ocho servicios. El contenido del CSV no está
transcrito aquí, por lo que se registra como resultado reportado por el
usuario.

------------------------------------------------------------------------

## 8. Firma y verificación con Cosign

### 8.1. Definir la referencia exacta de Auth

``` powershell
$ref = "docker.io/szubelza93/entradasya-auth@sha256:0ed0c6663aa6e0b241b468df57ca963eea25a06b9578b725ba48da6d1f6413ff"
```

### 8.2. Consultar artefactos asociados

``` powershell
cosign tree $ref
```

Antes de publicar correctamente la firma se observó:

``` text
No Supply Chain Security Related Artifacts found
```

Después de firmar, este comando puede mostrar los artefactos de
seguridad asociados a la imagen.

### 8.3. Firmar Auth

``` powershell
cosign sign --key C:\secretos\cosign.key --yes $ref
```

Tras introducir la contraseña correcta, Cosign informó:

``` text
Pushing signature to: index.docker.io/szubelza93/entradasya-auth
Codigo de salida: 0
```

El código `0` indica que el comando terminó satisfactoriamente.

### 8.4. Verificar Auth

``` powershell
cosign verify --key C:\secretos\cosign.pub $ref
```

La salida observada indicó que: - Se validaron los claims de Cosign. -
Se comprobó offline la existencia de los claims en el registro de
transparencia. - La firma se verificó con la clave pública indicada.

La salida identificó el mismo digest `sha256:0ed0...6413ff`.

### 8.5. Verificar los ocho servicios

Ejemplo de bucle para repetir la verificación:

``` powershell
$servicios = @(
    "auth",
    "events",
    "orders",
    "payments",
    "tickets",
    "notifications",
    "checkin",
    "web"
)

foreach ($s in $servicios) {
    $ref = (Get-Content "C:\secretos\digest-$s.txt" -Raw).Trim()

    Write-Host "`nVERIFICANDO $s" -ForegroundColor Cyan
    cosign verify --key C:\secretos\cosign.pub $ref

    if ($LASTEXITCODE -eq 0) {
        Write-Host "$s : FIRMA VALIDA" -ForegroundColor Green
    } else {
        Write-Host "$s : FIRMA INVALIDA" -ForegroundColor Red
    }
}
```

**Condición esencial:** la clave pública debe corresponder a la clave
privada con la que se firmó cada digest. Si hubo rotación de claves,
debe utilizarse la pública histórica adecuada para cada imagen.

------------------------------------------------------------------------

## 9. Estado de los contenedores y pruebas de conectividad

### 9.1. Contenedores activos

Se ejecutó:

``` powershell
docker ps
```

La salida compartida mostró los ocho contenedores en estado `Up` y
`healthy`:

  Contenedor                        Puerto
  ---------------------------- -----------
  `entradasya-auth`                   3001
  `entradasya-events`                 3002
  `entradasya-orders`                 3003
  `entradasya-payments`               3004
  `entradasya-tickets`                3005
  `entradasya-notifications`          3006
  `entradasya-checkin`                3007
  `entradasya-web`               5173 → 80

Formato de presentación:

``` powershell
docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}"
```

`healthy` significa que el HEALTHCHECK definido para el contenedor está
pasando. No demuestra por sí solo que todos los flujos de negocio
funcionen ni que el contenedor haya sido desplegado desde un digest
verificado.

### 9.2. Comprobar puertos TCP desde Windows

``` powershell
$ip = docker-machine ip default
$puertos = 3001,3002,3003,3004,3005,3006,3007

foreach ($p in $puertos) {
    Write-Host "`nProbando $ip puerto $p" -ForegroundColor Cyan
    Test-NetConnection $ip -Port $p -InformationLevel Quiet
}
```

`True` indica que se pudo abrir una conexión TCP al puerto. No valida el
endpoint HTTP ni la lógica de la aplicación.

### 9.3. Comprobar endpoints HTTP con rutas específicas

``` powershell
$ip = docker-machine ip default

$pruebas = @(
    @{ Servicio = "auth";          Puerto = 3001; Ruta = "/health" },
    @{ Servicio = "events";        Puerto = 3002; Ruta = "/api/events/health" },
    @{ Servicio = "orders";        Puerto = 3003; Ruta = "/health" },
    @{ Servicio = "payments";      Puerto = 3004; Ruta = "/health" },
    @{ Servicio = "tickets";       Puerto = 3005; Ruta = "/health" },
    @{ Servicio = "notifications"; Puerto = 3006; Ruta = "/health" },
    @{ Servicio = "checkin";       Puerto = 3007; Ruta = "/health" }
)

foreach ($prueba in $pruebas) {
    $url = "http://${ip}:$($prueba.Puerto)$($prueba.Ruta)"
    Write-Host "`nProbando $($prueba.Servicio): $url" -ForegroundColor Cyan

    try {
        $respuesta = Invoke-RestMethod -Uri $url -TimeoutSec 5
        Write-Host "RESPUESTA HTTP OK" -ForegroundColor Green
        $respuesta | Format-List
    }
    catch {
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    }
}
```

La ruta de Events es distinta; no se debe probar `/health` en todos los
servicios de forma indiscriminada.

### 9.4. Comprobar el frontend

``` powershell
$ip = docker-machine ip default
Invoke-WebRequest "http://${ip}:5173" -UseBasicParsing
```

Una respuesta HTTP satisfactoria indica que el frontend responde. Para
validar la aplicación completa se deben probar también autenticación,
navegación, llamadas API y operaciones de negocio.

### 9.5. Diagrama de conectividad

``` mermaid
flowchart TB
    WIN["Windows / PowerShell"]
    IP["192.168.99.101<br/>Boot2Docker"]
    DOCKER["Docker Engine"]
    WIN --> IP --> DOCKER
    DOCKER --> AUTH["Auth :3001"]
    DOCKER --> EVENTS["Events :3002"]
    DOCKER --> ORDERS["Orders :3003"]
    DOCKER --> PAY["Payments :3004"]
    DOCKER --> TICKETS["Tickets :3005"]
    DOCKER --> NOTIF["Notifications :3006"]
    DOCKER --> CHECK["Checkin :3007"]
    DOCKER --> WEB["Web :5173 → 80"]
```

------------------------------------------------------------------------

## 10. Incidencias y correcciones

  ----------------------------------------------------------------------------------
  Incidencia observada         Causa                   Corrección
  ---------------------------- ----------------------- -----------------------------
  `path ".\auth" not found`    Se ejecutó desde        Volver a la raíz del
                               `C:\secretos`           repositorio

  Ruta con `>` inválida        Se copió el prompt como Escribir solo la ruta
                               parte de la ruta        

  `invalid reference format`   `$u` estaba vacío       Definir `$u = "szubelza93"`
                                                       antes de interpolarlo

  `cosign` no reconocido       PATH configurado solo   Añadir `C:\cosign` al PATH de
                               en sesión anterior      usuario

  `No signatures found`        Aún no había firma      Firmar correctamente y
                               publicada para ese      verificar otra vez
                               digest                  

  `decryption failed`          Contraseña incorrecta   Introducir la contraseña
                               para la clave privada   correcta
                               vigente                 

  `localhost` no responde      Docker Engine corre     Usar
                               dentro de Boot2Docker   `docker-machine ip default`
  ----------------------------------------------------------------------------------

------------------------------------------------------------------------

## 11. Solución estándar recomendada: firmar, verificar y desplegar por digest

La solución estándar es separar las etapas y hacer que el despliegue se
detenga si la verificación falla.

``` mermaid
flowchart TD
    SOURCE["Código fuente y Dockerfile"]
    BUILD["Construir imagen"]
    TAG["Etiquetar para Docker Hub"]
    PUSH["Publicar imagen"]
    DIGEST["Obtener digest del registry"]
    SIGN["Firmar digest con Cosign"]
    VERIFY["Verificar con clave pública"]
    OK{"¿Verificación válida?"}
    DEPLOY["Descargar y ejecutar por digest"]
    ABORT["Abortar despliegue"]
    TEST["Comprobar HEALTHCHECK y pruebas funcionales"]

    SOURCE --> BUILD --> TAG --> PUSH --> DIGEST --> SIGN --> VERIFY --> OK
    OK -->|Sí| DEPLOY --> TEST
    OK -->|No| ABORT
```

### 11.1. Ejemplo de publicación y captura del digest de Auth

``` powershell
$usuario = "szubelza93"
$servicio = "auth"
$imagenLocal = "entradasya-auth:1.0"
$imagenRemota = "$usuario/entradasya-$servicio:1.0"

docker tag $imagenLocal $imagenRemota
if ($LASTEXITCODE -ne 0) { throw "Falló docker tag" }

docker push $imagenRemota
if ($LASTEXITCODE -ne 0) { throw "Falló docker push" }

$repoDigest = docker inspect --format '{{index .RepoDigests 0}}' $imagenRemota
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($repoDigest)) {
    throw "No se pudo obtener el digest"
}

$repoDigest | Set-Content "C:\secretos\digest-$servicio.txt"
Write-Host "Digest publicado: $repoDigest"
```

### 11.2. Firmar

``` powershell
$ref = (Get-Content C:\secretos\digest-auth.txt -Raw).Trim()

cosign sign --key C:\secretos\cosign.key --yes $ref
if ($LASTEXITCODE -ne 0) {
    throw "La firma Cosign falló"
}
```

### 11.3. Verificar antes de ejecutar

``` powershell
$ref = (Get-Content C:\secretos\digest-auth.txt -Raw).Trim()

cosign verify --key C:\secretos\cosign.pub $ref
if ($LASTEXITCODE -ne 0) {
    throw "Firma no válida: despliegue cancelado"
}
```

### 11.4. Descargar y ejecutar por digest

Ejemplo de Auth, sujeto a que la red y el archivo de variables existan:

``` powershell
$authRef = (Get-Content C:\secretos\digest-auth.txt -Raw).Trim()

docker pull $authRef
if ($LASTEXITCODE -ne 0) { throw "No se pudo descargar Auth" }

docker rm -f entradasya-auth

docker run -d `
  --name entradasya-auth `
  --restart unless-stopped `
  --network entradasya-network `
  --env-file C:\secretos\auth.env `
  -p 3001:3001 `
  $authRef
```

Este ejemplo no constituye un despliegue completo de los ocho servicios.
Cada componente requiere sus variables, puertos, dependencias y
volúmenes particulares; Tickets, por ejemplo, puede necesitar un
volumen.

### 11.5. Limitación del Docker Engine utilizado

Docker Engine 19.03 no verifica automáticamente firmas Cosign al
ejecutar `docker run`. La verificación debe hacerse explícitamente antes
del despliegue o integrarse en un script/pipeline que impida ejecutar
una imagen si `cosign verify` falla.

------------------------------------------------------------------------

## 12. Seguridad y buenas prácticas

1.  Mantener `cosign.key` fuera del repositorio y restringir los
    permisos NTFS de `C:\secretos`.
2.  Conservar las claves públicas históricas asociadas a las imágenes ya
    firmadas.
3.  No generar un nuevo par de claves sin un plan de rotación.
4.  No incluir `.env`, contraseñas, tokens ni claves privadas en las
    imágenes.
5.  Usar `.dockerignore` para excluir archivos sensibles del contexto de
    construcción.
6.  Firmar y verificar por digest, no confiar únicamente en etiquetas
    como `:1.0`.
7.  Comprobar `$LASTEXITCODE` después de operaciones críticas.
8.  Diferenciar `healthy` (healthcheck) de firma válida (Cosign) y de
    pruebas funcionales.
9.  Los repositorios observados en Docker Hub eran públicos; confirmar
    que no contengan secretos ni datos privados.
10. Docker Engine 19.03 es antiguo. Mantenerlo por las limitaciones del
    equipo no elimina los riesgos ni las limitaciones de compatibilidad;
    planificar una actualización.
11. El uso de Rekor/transparencia puede publicar datos asociados a la
    firma de forma inmutable. Revisar las implicaciones antes de firmar
    artefactos con información personal.
12. `--allow-insecure-registry` se reserva para registries HTTP
    configurados como inseguros; no es necesario para Docker Hub por
    HTTPS.

------------------------------------------------------------------------

## 13. Evidencias para presentar al docente

  --------------------------------------------------------------------------------------------------
  Evidencia               Comando/recurso                                    Qué demuestra
  ----------------------- -------------------------------------------------- -----------------------
  Versiones Docker        `docker version`                                   Cliente y Engine
                                                                             conectados

  Información del daemon  `docker info`                                      Configuración del
                                                                             Engine

  Imágenes locales        `docker images`                                    Imágenes presentes
                                                                             localmente

  Repositorios            `https://hub.docker.com/repositories/szubelza93`   Ocho repositorios
                                                                             publicados

  Versión Cosign          `cosign version`                                   Herramienta instalada

  Existencia de claves    `Get-ChildItem C:\secretos\cosign*`                Archivos de claves
                                                                             presentes

  Digest                  `Get-Content C:\secretos\digests-dockerhub.txt`    Identidad de
                                                                             manifiestos

  Artefactos de firma     `cosign tree <referencia>`                         Artefactos relacionados

  Verificación            `cosign verify --key ... <digest>`                 Firma válida para el
                                                                             digest

  Contenedores            `docker ps`                                        Estado y healthchecks

  Conectividad            `Test-NetConnection`, `Invoke-RestMethod`          Acceso TCP y respuesta
                                                                             HTTP
  --------------------------------------------------------------------------------------------------

Archivos de evidencia informados:

``` text
C:\secretos\digest-auth.txt
C:\secretos\digest-checkin.txt
C:\secretos\digest-events.txt
C:\secretos\digest-notifications.txt
C:\secretos\digest-orders.txt
C:\secretos\digest-payments.txt
C:\secretos\digest-tickets.txt
C:\secretos\digest-web.txt
C:\secretos\digests-dockerhub.txt
reporte-verificacion.csv
```

No entregar `cosign.key`, contraseñas, tokens ni archivos `.env` como
evidencia.

------------------------------------------------------------------------

## 14. Referencias oficiales

1.  Docker Docs --- `docker image push`:
    <https://docs.docker.com/reference/cli/docker/image/push/>
2.  Docker Docs --- publicar imágenes en Docker Hub:
    <https://docs.docker.com/docker-hub/repos/manage/hub-images/push/>
3.  Docker Docs --- `docker image tag`:
    <https://docs.docker.com/reference/cli/docker/image/tag/>
4.  Docker Docs --- `docker login`:
    <https://docs.docker.com/reference/cli/docker/login/>
5.  Docker Docs --- `docker image inspect`:
    <https://docs.docker.com/reference/cli/docker/image/inspect/>
6.  Docker Docs --- `docker image pull` y referencias por digest:
    <https://docs.docker.com/reference/cli/docker/image/pull/>
7.  Docker Docs --- `HEALTHCHECK`:
    <https://docs.docker.com/reference/dockerfile/#healthcheck>
8.  Sigstore Cosign --- documentación oficial:
    <https://docs.sigstore.dev/cosign/>
9.  Sigstore Cosign --- repositorio y versiones:
    <https://github.com/sigstore/cosign>
10. Sigstore --- registro de transparencia:
    <https://docs.sigstore.dev/logging/overview/>
11. Docker Learn --- firmar y verificar imágenes por digest:
    <https://docs.docker.com/learn/content/prove-where-your-image-came-from/>

Las referencias explican que Docker etiqueta y publica imágenes en un
registry, que el digest identifica el manifiesto, y que Cosign
firma/verifica el digest. Una firma válida prueba la integridad y la
aprobación por quien controla la clave; no garantiza que el software
esté libre de vulnerabilidades ni describe por sí sola cómo fue
construido.

------------------------------------------------------------------------

## 15. Conclusiones

1.  Se construyeron imágenes Docker para los ocho componentes del
    proyecto EntradasYa.
2.  Se publicaron ocho repositorios en Docker Hub bajo `szubelza93`,
    según la captura compartida.
3.  Se instaló Cosign v3.1.6 y se generaron claves en `C:\secretos`.
4.  Auth fue firmado y verificado directamente en la sesión; la salida
    confirmó validación de claims, transparencia y firma con la clave
    pública.
5.  El usuario informó que el script actualizado firmó los ocho
    servicios y que `reporte-verificacion.csv` registró `VERIFICADA`
    para los ocho. El contenido del CSV no está transcrito en este
    resumen.
6.  La salida de `docker ps` mostró ocho contenedores `healthy`.
7.  Se identificó que las pruebas desde Windows deben dirigirse a la IP
    de Boot2Docker, no asumir que `localhost` apunta a la VM.
8.  Aún debe demostrarse que los contenedores actuales fueron
    desplegados usando los mismos digest que se verificaron. La
    publicación y firma no implican automáticamente un despliegue por
    digest.

## 16. Recomendaciones y próximos pasos

### Prioridad alta

-   Repetir la verificación de los ocho digest y conservar las salidas
    completas.
-   Confirmar que cada digest se verifica con la clave pública que
    corresponde a su clave privada de firma.
-   Crear un procedimiento que aborte el despliegue si `cosign verify`
    falla.
-   Desplegar cada servicio usando `repositorio@sha256:...`.
-   Registrar el digest utilizado por cada contenedor y compararlo con
    el que se verificó.
-   Ejecutar pruebas HTTP usando las rutas específicas de cada servicio
    y probar flujos funcionales de la web.

### Prioridad media

-   Conservar CSV, digest y capturas de Docker Hub como evidencia.
-   Revisar los ocho Dockerfile y `.dockerignore`.
-   Confirmar que no se publicaron secretos dentro de las imágenes.
-   Documentar variables de entorno y volúmenes sin revelar sus valores.
-   Preparar un script de despliegue idempotente, con comprobación de
    errores y recuperación.

### Evolución del laboratorio

-   Planificar la actualización de Docker Engine y del entorno de
    virtualización cuando el equipo lo permita.
-   Integrar firma y verificación en un pipeline CI/CD.
-   Evaluar attestations/provenance para demostrar cómo se construyó
    cada imagen.
-   Incorporar Falco u otra solución de monitoreo de seguridad en tiempo
    de ejecución como etapa posterior.

**Estado documentado:** ocho repositorios publicados; Auth firmado y
verificado directamente en la sesión; verificación de los ocho servicios
reportada por el usuario mediante CSV; ocho contenedores observados
`healthy`. La verificación obligatoria previa al despliegue y la
ejecución por digest siguen siendo tareas pendientes.
