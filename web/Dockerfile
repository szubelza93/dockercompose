# ================= ETAPA 1: BUILD =================
FROM node:22.23.2-bullseye-slim@sha256:5736e7ef1f3f2109be7ef8aea0cbdf931804aee9a18c6760507b8ded078b25a9 AS build
WORKDIR /app

# Valor publico (no es un secreto); Vite lo incrusta al compilar
ARG VITE_APP_NAME=EntradasYa
ENV VITE_APP_NAME=$VITE_APP_NAME

COPY package*.json ./
RUN npm ci

COPY . .
RUN npm run build


# ================= ETAPA 2: RUNTIME =================
# Solo los archivos estaticos compilados
FROM scratch AS runtime
COPY --from=build /app/dist /site


# ================= ETAPA 3: PRODUCTION =================
FROM nginx:1.27-alpine@sha256:65645c7bb6a0661892a8b03b89d0743208a18dd2f3f17a54ef4b76fb8e2f2a10 AS production

COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=runtime /site /usr/share/nginx/html

EXPOSE 80

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1/ || exit 1
