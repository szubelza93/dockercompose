# ================= ETAPA 1: BUILD =================
FROM node:22.23.2-bullseye-slim@sha256:5736e7ef1f3f2109be7ef8aea0cbdf931804aee9a18c6760507b8ded078b25a9 AS build
WORKDIR /app

COPY package*.json ./
RUN npm ci

COPY . .
RUN npm run contract:emit
RUN npm run build


# ================= ETAPA 2: RUNTIME =================
# Misma carpeta, sin dependencias de desarrollo
FROM build AS runtime
ENV NODE_ENV=production
RUN npm prune --omit=dev && npm cache clean --force


# ================= ETAPA 3: PRODUCTION =================
FROM node:22.23.2-bullseye-slim@sha256:5736e7ef1f3f2109be7ef8aea0cbdf931804aee9a18c6760507b8ded078b25a9 AS production
WORKDIR /app
ENV NODE_ENV=production
ENV PORT=3001

COPY --from=runtime --chown=node:node /app /app

USER node
EXPOSE 3001

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD node -e "fetch('http://localhost:3001/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "dist/main.js"]