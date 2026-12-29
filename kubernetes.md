# ALZAIX AI Gateway · Helm chart (Kubernetes and OpenShift)

The corporate way to run ALZAIX: separate replicas for traffic, console and background tasks, autoscaling, rolling upgrades with database migrations, and your own PostgreSQL. For one server, the [installer](https://github.com/alzaix-ai-gateway/installer) is simpler.

| Component | Serves | Default |
|---|---|---|
| `data-plane` | `/v1/**` (OpenAI, Anthropic and Gemini formats, MCP proxy), `/api/v1/chat`, `/api/v1/inspect` | 2 to 6 replicas, CPU autoscaling, disruption budget |
| `control-plane` | console and administration API | 1 replica |
| `worker` | FinOps automation, reconciliation, health checks, partition maintenance | 1 replica, no traffic |
| migration job | database migrations before each install and upgrade | Helm hook |

`topology: single` runs everything in one deployment instead (small clusters, demos).

## Requirements

- Kubernetes 1.27+ or OpenShift 4.14+, Helm 3.
- PostgreSQL 16+ reachable from the cluster, with a user that has `CREATEROLE` for the migration job (managed services such as Amazon RDS, Azure Database or Cloud SQL work; so does CloudNativePG).
- A license (free 30-day trial at [alzaix.ai/#trial](https://alzaix.ai/#trial)); you can also paste it later in the console.

## 1. Create the Secret

The chart never creates passwords: they stay in one Secret that you control (or sync with External Secrets from Vault or a cloud secret manager).

```bash
kubectl create namespace alzaix
rand() { LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c "$1"; }
kubectl -n alzaix create secret generic alzaix \
  --from-literal=ALZAIX_ADMIN_PASSWORD="$(rand 44)" \
  --from-literal=ALZAIX_ENCRYPTION_KEY="$(head -c 32 /dev/urandom | base64)" \
  --from-literal=ALZAIX_DB_ADMIN_PASSWORD='<password of database.adminUser>' \
  --from-literal=ALZAIX_CATALOG_PASSWORD="$(rand 40)" \
  --from-literal=ALZAIX_FLOW_PASSWORD="$(rand 40)" \
  --from-literal=ALZAIX_LICENSE='alzaix1....'
```

Back up this Secret: without `ALZAIX_ENCRYPTION_KEY`, stored provider keys and conversations cannot be read.

## 2. Install

```bash
helm install alzaix oci://ghcr.io/alzaix-ai-gateway/charts/alzaix --version 0.9.2 -n alzaix \
  --set organization.tenantId="$(uuidgen | tr 'A-Z' 'a-z')" \
  --set organization.name="My Company" \
  --set database.host=postgres.example.internal \
  --set secrets.existingSecret=alzaix \
  --set ingress.enabled=true --set ingress.host=ai.example.com --set ingress.tlsSecret=ai-example-tls
```

Keep the `tenantId` you chose: it identifies your organization in the database. Store your settings in a values file rather than `--set` for upgrades.

Applications then use `https://ai.example.com/v1` as their base URL with an ALZAIX key (`alzaix_…`), and the console is at `https://ai.example.com/console/`.

## OpenShift

```bash
helm install alzaix … --set openshift.enabled=true --set route.enabled=true --set route.host=ai.apps.example.com
```

`openshift.enabled` lets OpenShift assign the user id (the pods run under the default `restricted-v2` policy: non-root, read-only file system, no capabilities). `route.enabled` creates edge-TLS Routes for the API and the console on one host.

## Single sign-on

```yaml
auth:
  mode: sso
  sso:
    issuer: https://login.example.com/realms/company
    audience: alzaix-gateway
    clientId: alzaix-console
```

Your identity provider needs a public client with PKCE whose redirect URI is `https://<host>/console/index.html`, and access tokens with your audience and a `tenant_id` claim equal to `organization.tenantId`. Registering the first administrator is done with our help for now: [contact@alzaix.ai](mailto:contact@alzaix.ai).

## Security defaults

- Non-root, read-only root file system, all Linux capabilities dropped, `RuntimeDefault` seccomp, no service account token.
- Expose the gateway only through HTTPS (Ingress with TLS or an OpenShift Route).
- `networkPolicy.enabled=true` limits who reaches the gateway pods (this namespace plus `allowFromNamespaces`, e.g. your ingress controller) and blocks all traffic to the worker.

## Upgrade and remove

```bash
helm upgrade alzaix oci://ghcr.io/alzaix-ai-gateway/charts/alzaix --version <new> -n alzaix -f my-values.yaml
helm uninstall alzaix -n alzaix   # the database and the Secret stay
```

Each upgrade runs the migration job first; pods are replaced one at a time with no downtime.

## Known limits in 0.9

- Concurrency limits apply per data-plane replica; global limits are on the roadmap.
- With `topology: split`, Discovery (live traffic in the console) shows nothing yet; use `single` to demo it.
- Load and failure tests across replicas are in progress; numbers will be published when measured.

## Trying it on a laptop

```bash
helm pull oci://ghcr.io/alzaix-ai-gateway/charts/alzaix --version 0.9.2 --untar && cd alzaix
kubectl create namespace alzaix
# create the Secret as in step 1, with any ALZAIX_DB_ADMIN_PASSWORD
kubectl -n alzaix apply -f examples/postgres-dev.yaml
helm install alzaix . -n alzaix -f examples/values-dev.yaml --set organization.tenantId="$(uuidgen | tr 'A-Z' 'a-z')"
kubectl -n alzaix port-forward svc/alzaix-control-plane 8080:8080   # console at http://localhost:8080/console/
```
