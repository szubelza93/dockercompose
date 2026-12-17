# AGENTS.md

EntradasYa is seven backend services plus a React frontend (eight deployable components). There is no root `package.json`, workspace, or lockfile, and no CI: install and run commands inside each service directory. Each service has its own `node_modules` and `package-lock.json`; `dist/` is generated output, so edit `src/` or `index.js`.

## Services

| Directory | Port | Stack | Notes |
| --- | --- | --- | --- |
| `auth` | 3001 | NestJS 12 (ESM), Prisma 8 | issues JWTs; only service with lint/tests |
| `events` | 3002 | Express 4, Sequelize | Cloudinary image uploads |
| `orders` | 3003 | Express 5, `pg` | orchestrates a purchase |
| `payments` | 3004 | Express 5, `pg` | test cards ending in `0000` are rejected |
| `tickets` | 3005 | Express 4, Sequelize | writes PDFs under `storage/tickets` |
| `notifications` | 3006 | Express 5 | SMTP only, no database |
| `checkin` | 3007 | Express 5, `pg` | uses the tickets database by default |
| `web` | 5173 | Vite + React | nginx listens on :80 in the image |

Ports above are the service defaults (confirmed in the backend `.env` files). `web/src/api/axiosClient.js` always calls `/api/*`; the Spanish prefixes are rewritten by `web/vite.config.js` (dev) and `web/nginx.conf` (prod):

- `/api/eventos` -> `/api/events`, `/api/notificaciones` -> `/api/notifications`
- `/api/ordenes`, `/api/checkin` -> service root
- `/api/auth` -> auth root
- `/api/reportes` has no service: nginx returns 404 and `OrganizadorVentas.jsx` silently swallows the error.

Add any new backend path to both proxy files. `web/nginx.conf` is baked into the web image; `nginx/entradasyadb.conf` is a separate bare-metal config copied by `scripts/setup-nginx.sh` and has a hardcoded root path.

## Commands

Run from the service directory:

```powershell
# backend services
npm run dev          # auth uses: npm run start:dev
npm start            # auth production: npm run start:prod
npm run build        # auth and web only

# auth verification
npm run lint         # oxlint --type-aware
npm test
npm test -- --runInBand src/auth/dto/register.dto.spec.ts
```

Only `auth` has real lint/tests; `orders` has a placeholder `test` script that always exits 1, and `web` has no lint/test. Build Docker images from the repo root with the explicit multi-stage target:

```powershell
# repeat for each service directory
docker build --target production -t entradasya-auth:1.0 .\auth
```

There is no root command that starts the stack. Each backend service loads its own `.env` and `prestart`/`predev` run migrations, so a service will not boot without reachable PostgreSQL (except `notifications`, which is SMTP-only, and `web`).

## Database and migrations

- Schema changes go in `<service>/db/migrations/*.sql`. `scripts/db-migrate.js` applies them and records a SHA-256 checksum in `<service>_schema_migrations`.
- Never edit an already-applied SQL file: the next start aborts with a checksum mismatch. Add a new numbered file instead.
- `events/src/migrations/*.js` (Sequelize) and `auth/migrations/` (Prisma history) are **not** used by the runner. Do not add schema changes there.
- `auth`'s `npm run db:migrate` is the shared SQL runner, not Prisma. For Prisma 8, edit `src/prisma/contract.prisma` and run `npm run contract:emit`; `contract.json`/`contract.d.ts` are committed and the Docker build regenerates them. There is no `prisma generate`.
- The runner supports only `auth|checkin|events|orders|payments|tickets`; `notifications` and `web` have no schema.

## Cross-service auth and flow

- Services that verify user JWTs (`auth`, `events`, `orders`, `tickets`, `checkin`) share the same `JWT_SECRET` (HS256); `payments` and `notifications` use shared API keys instead. Tokens carry numeric `sub`, `email`, and `role` (`cliente|organizador|portero`). `tickets` refuses to boot if the secret is shorter than 32 chars or contains placeholder text.
- Shared internal secrets: `API_KEY` between `orders` and `payments` (`x-api-key`); `ORDERS_API_KEY` between `orders` and `events`/`tickets`/`notifications` (`x-orders-key`).
- Purchase path: `orders` -> `events` reserve -> `payments` -> `tickets` generate -> `notifications`. `checkin` calls `tickets` to validate/check in.
- The READMEs mention an issuer check, but the code does not verify `iss`; do not rely on that claim.

## Local gotchas

- `notifications` verifies SMTP before listening and exits if it fails; it needs real Yahoo credentials/app password.
- `checkin` `/health` returns 503 if PostgreSQL or `tickets` is unavailable.
- Full `npm test` in `auth` currently fails on Node 22 (observed 22.24): `src/app.controller.spec.ts` imports ESM-only `@nestjs/testing` ("Must use import to load ES Module"). The DTO spec passes; run individual specs. `npm run lint` and `npm run build` pass.
- `.env` files are present in every backend service. Treat them as secrets: do not print or commit them; service `.dockerignore` files exclude them from images.

## Docker and deployment

`compose.yaml` is a deployment manifest, not a local dev setup. It pulls prebuilt images pinned by digest from Docker Hub namespace `szubelza93` and expects:

- one env file per backend service at `C:/secretos/<service>.env`
- external network `entradasya-network`
- external volume `entradasya-tickets-storage`

Backend images use `node:22.23.2-bullseye-slim`; web builds on that image and serves via nginx. Every Dockerfile exposes a `production` stage. The documented lab host runs Docker Toolbox/Boot2Docker, where published ports are reached through `docker-machine ip default`, not `localhost`. Build/push/sign/verify-by-digest notes are in `resumen_EntradasYa_DockerHub_Cosign(1).md`.

## Existing instruction files

- `auth/AGENTS.md` — NestJS 12/ESM notes; relative imports use `.js` suffixes.
- `resumen_EntradasYa_DockerHub_Cosign(1).md` — Docker Hub, Cosign, and digest deployment lab notes.
