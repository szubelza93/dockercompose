# EntradasYa

Plataforma de venta y gestión de entradas para eventos. El proyecto está compuesto por siete microservicios backend en Node.js y una aplicación web en React, organizados como proyectos npm independientes dentro de este repositorio.

Repositorio: <https://github.com/szubelza93/dockercompose>

## Arquitectura

```mermaid
flowchart LR
    Web["Web (React + Vite)"] --> Proxy["Proxy /api/*"]
    Proxy --> Auth["auth :3001"]
    Proxy --> Events["events :3002"]
    Proxy --> Orders["orders :3003"]
    Proxy --> Payments["payments :3004"]
    Proxy --> Tickets["tickets :3005"]
    Proxy --> Notifications["notifications :3006"]
    Proxy --> Checkin["checkin :3007"]

    Orders -->|reserva cupos| Events
    Orders -->|procesa pago| Payments
    Orders -->|genera entradas| Tickets
    Orders -->|envía confirmación| Notifications
    Checkin -->|valida y registra ingreso| Tickets
```

`orders` coordina la compra: reserva cupos en `events`, procesa el pago en `payments`, genera las entradas en `tickets` y envía la confirmación desde `notifications`. `checkin` consulta y actualiza las entradas en `tickets`.

## Servicios

| Directorio | Puerto | Stack | Base de datos | Descripción |
| --- | --- | --- | --- | --- |
| [`auth`](auth/README.md) | 3001 | NestJS 12, Prisma 8 | PostgreSQL | Registro, login y emisión de JWT |
| [`events`](events/README.md) | 3002 | Express 4, Sequelize | PostgreSQL | Eventos, sectores, cartelera y reservas |
| [`orders`](orders/README.md) | 3003 | Express 5, `pg` | PostgreSQL | Orquestación de compras e historial |
| [`payments`](payments/README.md) | 3004 | Express 5, `pg` | PostgreSQL | Procesamiento de pagos de prueba |
| [`tickets`](tickets/README.md) | 3005 | Express 4, Sequelize | PostgreSQL | Generación de entradas PDF con QR, descarga y validación |
| [`notifications`](notifications/README.md) | 3006 | Express 5 | Sin base de datos | Envío de correos por SMTP |
| [`checkin`](checkin/README.md) | 3007 | Express 5, `pg` | PostgreSQL | Registro de ingresos y estadísticas por evento |
| [`web`](web/README.md) | 5173 | Vite, React | Sin base de datos | Interfaz de cliente, organizador y portero |

Los puertos son los valores por defecto; cada servicio backend puede cambiarlos con la variable `PORT` de su `.env`.

### Roles

Los usuarios pueden tener rol `cliente`, `organizador` o `portero`. Los tokens JWT incluyen `sub`, `email`, `role` y `name`.

## Requisitos

- Node.js 22 (recomendado; las imágenes Docker usan `node:22.23.2-bullseye-slim`) y npm.
- PostgreSQL 15 o superior para los servicios con base de datos.
- Cuenta de Cloudinary para subir imágenes de eventos (`events`).
- Cuenta de Yahoo y contraseña de aplicación SMTP para `notifications`.
- Docker Desktop o Docker Toolbox (opcional, para el despliegue con `compose.yaml`).

## Puesta en marcha local

Cada servicio tiene su propio `package.json`, `node_modules` y `package-lock.json`; no hay un workspace npm en la raíz.

### 1. Clonar e instalar dependencias

```powershell
git clone https://github.com/szubelza93/dockercompose.git
cd dockercompose

$servicios = 'auth','events','orders','payments','tickets','notifications','checkin','web'
foreach ($s in $servicios) {
    Push-Location $s
    npm install
    Pop-Location
}
```

### 2. Configurar variables de entorno

Copia los ejemplos de cada backend y completa los valores reales:

```powershell
foreach ($s in 'auth','events','orders','payments','tickets','notifications','checkin') {
    if (-not (Test-Path "$s\.env")) {
        Copy-Item "$s\.env.example" "$s\.env"
    }
}
```

Configura como mínimo:

- Las credenciales de PostgreSQL de cada servicio.
- El mismo `JWT_SECRET` en `auth`, `events`, `orders`, `tickets` y `checkin`.
- `API_KEY` con el mismo valor en `orders` y `payments`.
- `ORDERS_API_KEY` con el mismo valor en `orders`, `events`, `tickets` y `notifications`.
- Las credenciales de Cloudinary en `events`.
- Las credenciales SMTP y `EMAIL_FROM` en `notifications`.

`web` no requiere variables `.env` para funcionar. No coloques secretos en variables `VITE_*`: se incluyen en el bundle público.

### 3. Preparar las bases de datos

Crea las bases de datos PostgreSQL que configuraste en cada `.env`. Las migraciones se aplican automáticamente al ejecutar `npm run dev` o `npm start`, o manualmente con:

```powershell
cd auth
npm run db:migrate
```

Repite el comando en cada servicio que use base de datos. `checkin` usa por defecto la misma base de datos que `tickets`.

### 4. Iniciar los servicios

Abre una terminal por servicio. Orden recomendado: `auth`, `events`, `payments`, `tickets`, `notifications`, `orders`, `checkin` y `web`.

```powershell
# auth
cd auth
npm run start:dev
```

```powershell
# events, orders, payments, tickets, notifications, checkin o web
cd events   # sustituye por el directorio del servicio
npm run dev
```

La aplicación web queda disponible en <http://localhost:5173> y reenvía las rutas `/api/*` a los microservicios.

## Variables de entorno y secretos

| Variable | Servicios | Notas |
| --- | --- | --- |
| `JWT_SECRET` | `auth`, `events`, `orders`, `tickets`, `checkin` | Mismo valor en todos. Mínimo 32 caracteres; `tickets` rechaza secretos cortos o de ejemplo. |
| `API_KEY` | `orders`, `payments` | Secreto compartido para llamadas internas (`x-api-key`). Mínimo 32 caracteres. |
| `ORDERS_API_KEY` | `orders`, `events`, `tickets`, `notifications` | Secreto compartido para llamadas internas (`x-orders-key`). Mínimo 32 caracteres. |
| `DATABASE_URL` o `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD` | `auth`, `events`, `orders`, `payments`, `tickets`, `checkin` | Conexión PostgreSQL. Cada servicio documenta su formato en su README. |
| `CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`, `CLOUDINARY_API_SECRET` | `events` | Necesarias para crear eventos con imagen. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, `SMTP_USER`, `SMTP_PASS`, `EMAIL_FROM` | `notifications` | Si la conexión SMTP falla al iniciar, el servicio termina. |
| `EVENTS_URL`, `PAYMENTS_URL`, `TICKETS_URL`, `NOTIFICATIONS_URL`, `WEB_URL` | `orders` | URLs de los servicios y de la web para completar una compra. |
| `TICKETS_URL` | `checkin` | URL base de `tickets` (por defecto `http://127.0.0.1:3005/api/tickets`). |
| `TICKETS_STORAGE` | `tickets` | Carpeta de PDFs; por defecto `storage/tickets`. |
| `CORS_ORIGIN` | `events`, `tickets`, `checkin` | Orígenes permitidos separados por coma. |

Los archivos `.env`, `cosign.key` y los PDFs generados están excluidos por `.gitignore`. No los subas al repositorio ni los incluyas en imágenes Docker.

## Rutas del frontend y proxy

El cliente web siempre llama a rutas bajo `/api`. En desarrollo, `web/vite.config.js` reescribe los prefijos; en producción lo hace `web/nginx.conf` dentro de la imagen de `web`.

| Ruta pública | Destino | Reescritura |
| --- | --- | --- |
| `/api/auth/*` | `auth` | Quita `/api/auth` |
| `/api/eventos/*` | `events` | `/api/eventos` -> `/api/events` |
| `/api/ordenes/*` | `orders` | Quita `/api/ordenes` |
| `/api/pagos/*` | `payments` | Se reenvía sin cambios; `payments` no define rutas `/api/pagos` |
| `/api/tickets/*` | `tickets` | Se reenvía sin cambios |
| `/api/notificaciones/*` | `notifications` | `/api/notificaciones` -> `/api/notifications` |
| `/api/checkin/*` | `checkin` | Quita `/api/checkin` |
| `/api/reportes/*` | Sin servicio | Nginx responde `404`; la página de ventas del organizador lo maneja silenciosamente |

Si agregas una ruta nueva, actualiza tanto `web/vite.config.js` como `web/nginx.conf`.

## Base de datos y migraciones

- Las migraciones son archivos SQL en `<servicio>/db/migrations/` y las aplica el script compartido `scripts/db-migrate.js`.
- Cada servicio registra versión y checksum en `<servicio>_schema_migrations`. No edites una migración ya aplicada: agrega un archivo SQL nuevo.
- `npm run db:migrate` es seguro de repetir y también se ejecuta automáticamente antes de `npm run dev` y `npm start`.
- `auth` usa Prisma 8: edita `auth/src/prisma/contract.prisma` y ejecuta `npm run contract:emit` para regenerar `contract.json` y `contract.d.ts`. No se usa `prisma generate`.
- `notifications` y `web` no tienen esquema ni migraciones.
- Las carpetas `events/src/migrations/` (Sequelize) y `auth/migrations/` (historial de Prisma) no las usa el runner de migraciones.

## Pruebas y lint

Solo `auth` incluye lint y pruebas reales:

```powershell
cd auth
npm run lint
npm run build
npm test
npm test -- --runInBand src/auth/dto/register.dto.spec.ts
```

`npm run lint` y `npm run build` pasan. En Node 22 el suite completo de `npm test` falla actualmente en `src/app.controller.spec.ts` porque `@nestjs/testing` es ESM y Jest no lo carga en ese entorno; el spec de DTO sí pasa. El script `test` de `orders` es un placeholder que siempre termina con error. Para `web`, la verificación recomendada es `npm run build`.

## Docker y despliegue

`compose.yaml` es un manifiesto de despliegue, no un entorno de desarrollo local. Usa imágenes ya construidas y fijadas por digest en Docker Hub bajo el namespace `szubelza93`.

Requisitos del compose:

- Un archivo de entorno por servicio backend en `C:/secretos/<servicio>.env`.
- La red externa `entradasya-network`.
- El volumen externo `entradasya-tickets-storage`.

Por ejemplo:

```powershell
docker network create entradasya-network
docker volume create entradasya-tickets-storage

docker compose up -d
```

Si usas la versión antigua de Docker Compose, sustituye `docker compose` por `docker-compose`. `web` se publica en el puerto `5173` y escucha en el puerto `80` dentro del contenedor.

Para construir una imagen local desde la raíz del repositorio:

```powershell
docker build --target production -t entradasya-auth:1.0 .\auth
```

Repite el proceso cambiando el directorio y el nombre de la imagen para cada servicio. El flujo de publicación en Docker Hub, firma y verificación con Cosign, y despliegue por digest está documentado en [`resumen_EntradasYa_DockerHub_Cosign(1).md`](resumen_EntradasYa_DockerHub_Cosign(1).md).

En el entorno de laboratorio con Docker Toolbox/Boot2Docker, los puertos publicados se alcanzan mediante `docker-machine ip default`, no con `localhost`.

## Estructura del repositorio

```text
.
├── auth/                 # Microservicio NestJS de autenticación
├── events/               # Microservicio de eventos y sectores
├── orders/               # Microservicio de órdenes
├── payments/             # Microservicio de pagos
├── tickets/              # Microservicio de entradas PDF/QR
├── notifications/        # Microservicio de correo SMTP
├── checkin/              # Microservicio de control de acceso
├── web/                  # Aplicación React + Vite
├── nginx/                # Configuración Nginx para despliegue sin contenedor
├── scripts/              # Runner de migraciones y configuración de Nginx
├── compose.yaml          # Despliegue de imágenes por digest
├── AGENTS.md             # Convenciones para agentes de desarrollo
└── resumen_EntradasYa_DockerHub_Cosign(1).md
```

## Documentación adicional

- [`AGENTS.md`](AGENTS.md): contexto técnico y convenciones para agentes.
- [`resumen_EntradasYa_DockerHub_Cosign(1).md`](resumen_EntradasYa_DockerHub_Cosign(1).md): laboratorio de Docker Hub, Cosign y verificación por digest.
- README de cada servicio: variables de entorno, endpoints y reglas de negocio detalladas.
