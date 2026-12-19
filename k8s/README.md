# Despliegue de EntradasYa en Kubernetes

Manifiestos para desplegar el proyecto completo (7 backends + PostgreSQL + web) en un
clúster de Kubernetes administrado. Probado sobre **AWS EKS** (Free plan, créditos de
AWS Free Tier).

## Arquitectura desplegada

```text
                       Service tipo LoadBalancer (puerto 80)
                              │
                              ▼
                     entradasya-web (nginx)
                              │  /api/*
        ┌──────────┬──────────┼──────────┬──────────┬──────────┬──────────┐
        ▼          ▼          ▼          ▼          ▼          ▼          ▼
      auth       events     orders    payments   tickets  notifications  checkin
      :3001      :3002     :3003      :3004      :3005      :3006        :3007
        │           │         │          │          │         │            │
        └───────────┴─────────┴──────────┴──────────┴─────────┘            │
                                    │                                      │
                                    ▼                                      │
                              postgres:5432                                │
                       (auth, events, orders, payments, tickets)           │
                                                                           │
                              checkin usa la base entradasya_tickets ◄─────┘
```

Todos los objetos viven en el namespace `entradasya`.

## Archivos

| Archivo | Contenido |
| --- | --- |
| `00-namespace.yaml` | Namespace `entradasya` |
| `01-postgres-init.yaml` | ConfigMap con `CREATE DATABASE` de las 5 bases |
| `02-postgres.yaml` | Deployment + Service de PostgreSQL 15 (`emptyDir`) |
| `03-migrations-job.yaml` | Job que aplica los SQL de `<servicio>/db/migrations/` |
| `10-auth.yaml` … `16-checkin.yaml` | Deployment + Service de cada backend |
| `20-web-nginx.yaml` | ConfigMap con `nginx.conf` adaptado a Kubernetes |
| `21-web.yaml` | Deployment de la web + Service `LoadBalancer` |
| `deploy.ps1` | Despliegue completo (genera los Secretos desde `C:\secretos`) |
| `destroy.ps1` | Borra namespace y cluster EKS |
| `eks-cluster.yaml` | Definición de referencia del cluster EKS |

## Decisiones de diseño

- **PostgreSQL en el clúster** con `emptyDir`: datos efímeros, suficiente para una demo.
  No se usa PVC para no depender de una StorageClass.
- **Migraciones con un Job**: `scripts/db-migrate.js` está fuera del contexto de build,
  por lo que no existe dentro de las imágenes. Los SQL son idempotentes
  (`IF NOT EXISTS`, `duplicate_object`) y el Job los aplica con `psql`.
- **Secretos generados en tiempo de despliegue** desde `C:\secretos\<servicio>.env`.
  `deploy.ps1` reescribe:
  - `DB_HOST`/`DB_USER`/`DB_PASSWORD` y `DATABASE_URL` → host `postgres`, contraseña única.
  - URLs `localhost:300x` / `127.0.0.1:300x` → Services `entradasya-*:300x`.
  - `CORS_ORIGIN` → `*` (el tráfico real entra por el proxy same-origin de nginx).
- **`nginx.conf` propio** (ConfigMap `web-nginx`): el del repositorio usa
  `resolver 127.0.0.11` (DNS de Docker) y variables `$up`. En Kubernetes se usan
  `proxy_pass` estáticos; nginx resuelve los Services al arrancar y los cachea,
  lo cual es seguro porque los ClusterIP son estables.
- **Los Services se llaman `entradasya-*`** para conservar los mismos upstreams.
- **initContainers** esperan a que exista el esquema de cada base (y la web espera a
  `entradasya-auth`) antes de arrancar el contenedor principal.
- **Liveness por TCP** y **readiness por `/health`**; así un backend que devuelve 503
  por dependencias caídas no entra en bucle de reinicios.
- **Recursos reducidos al mínimo** para caber en un único nodo de 4 GB: backends
  50m/64Mi de request (límite 500m/384Mi), PostgreSQL 50m/128Mi (300m/512Mi) y web
  25m/32Mi (150m/128Mi).
- **Nodo `c7i-flex.large`**: el plan FREE de AWS solo permite tipos elegibles para
  Free Tier. `t3.small`/`t8i.small` (2 GB) solo admiten 11 pods (el stack necesita
  ~14 contando kube-system), así que se usa `c7i-flex.large` (2 vCPU / 4 GB, hasta
  29 pods, ~0,0848 USD/h).

## Requisitos

- `kubectl` y `eksctl` (en `C:\Users\usuario93\bin\` en esta máquina).
- Los `.env` reales en `C:\secretos\` (`auth`, `events`, `orders`, `payments`,
  `tickets`, `notifications`, `checkin`).
- Cloudinary y SMTP configurados en esos `.env` (si SMTP falla, `notifications` no arranca).

## Despliegue paso a paso (AWS EKS)

### 1. Crear el clúster (una sola vez, ~12-15 min)

```powershell
$env:Path = "C:\Users\usuario93\bin;$env:Path"
eksctl create cluster --name entradasya-demo --region us-east-2 `
  --nodegroup-name workers --node-type c7i-flex.large --nodes 1 --nodes-min 1 --nodes-max 1 `
  --managed --vpc-nat-mode Disable
```

Actualiza el kubeconfig y comprueba el acceso:

```powershell
aws eks update-kubeconfig --name entradasya-demo --region us-east-2
kubectl get nodes
```

### 2. Desplegar la aplicación (~2-3 min + LoadBalancer)

```powershell
.\k8s\deploy.ps1
```

El script imprime la URL pública del LoadBalancer. La primera vez tarda 2-5 min en
asignarse (AWS crea un NLB y el DNS puede tardar un poco en propagar).

### 3. Verificar

```powershell
kubectl -n entradasya get pods
kubectl -n entradasya get services
kubectl -n entradasya logs job/db-migrate
```

## Coste estimado (30 minutos de demo)

Con los créditos de AWS Free Tier (cuenta en plan **FREE**, que no cobra a la tarjeta):

| Recurso | Precio us-east-2 | 30 min |
| --- | --- | --- |
| Control plane EKS | 0,10 USD/h | 0,050 USD |
| Nodo c7i-flex.large | 0,0848 USD/h | 0,042 USD |
| NLB | ~0,0225 USD/h | 0,011 USD |
| **Total** | | **≈ 0,10 USD** |

Sin NAT Gateway (`--vpc-nat-mode Disable`) se evitan ~0,045 USD/h.

## Eliminación (obligatoria al terminar)

```powershell
.\k8s\destroy.ps1
```

El script:
1. Borra el namespace `entradasya` (elimina pods y el LoadBalancer, que deja de costar).
2. Ejecuta `eksctl delete cluster --name entradasya-demo --region us-east-2 --wait`,
   que elimina nodegroup, VPC, subredes, Internet Gateway, roles IAM y stacks de
   CloudFormation.

Para conservar el clúster y borrar solo la aplicación:

```powershell
.\k8s\destroy.ps1 -SkipCluster
```

Comprobación final en consola AWS: **EC2 → Instancias**, **EC2 → Load Balancers**,
**CloudFormation** y **EKS → Clústeres** no deben quedar recursos de `entradasya-demo`.

## Alternativa: AKS (Azure) o GKE (Google)

Los manifiestos son portables; solo cambia cómo se crea el clúster y cómo se
obtiene el kubeconfig. Conviene saber:

- **AKS Free tier**: control plane a 0 USD (sin SLA); solo se pagan los nodos.
  Requiere `az` y `az aks get-credentials`.
- **GKE zonal**: el crédito de 74,40 USD/mes por cuenta de facturación cubre el
  control plane de un clúster zonal; los nodos se pagan aparte. Requiere `gcloud`
  y `gcloud container clusters get-credentials`.
- **EKS**: no tiene tier gratuito; el control plane cuesta 0,10 USD/h. Solo tiene
  sentido con créditos como los de esta cuenta.

En los tres casos el Service `entradasya-web` de tipo `LoadBalancer` obtiene una IP
pública sin cambios en los manifiestos.

## Solución de problemas

| Síntoma | Causa probable | Solución |
| --- | --- | --- |
| `kubectl` no conecta | kubeconfig sin actualizar | `aws eks update-kubeconfig --name entradasya-demo --region us-east-2` |
| `notifications` en CrashLoopBackOff | credenciales SMTP inválidas | Revisar `C:\secretos\notifications.env` y `kubectl -n entradasya logs deploy/entradasya-notifications` |
| Web carga pero `/api/*` da 502 | Un service no está listo | `kubectl -n entradasya get pods` y revisar `logs deploy/entradasya-web` |
| Job `db-migrate` falla | PostgreSQL aún no listo o SQL con error | `kubectl -n entradasya logs job/db-migrate` |
| LoadBalancer sin dirección | AWS aún provisionando | Esperar 2-5 min; `kubectl -n entradasya get svc entradasya-web` |
| Pods en `Pending` con `Too many pods` | El tipo de nodo limita los pods (p. ej. `t3.small` = 11) | Usar `c7i-flex.large` (29 pods) o borrar pods completados |
| `InvalidParameterCombination ... not eligible for Free Tier` | El plan FREE solo permite instancias elegibles | Usar `c7i-flex.large`, `t3.small`, `t8i.small` o `m7i-flex.large` |
| Namespace no termina de borrarse | LoadBalancer retenido | `kubectl -n entradasya delete svc entradasya-web` y reintentar |
