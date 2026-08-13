# CodePush Server on Azure Kubernetes Service (AKS)

Deploy the [Microsoft CodePush standalone server](https://github.com/microsoft/code-push-server) on AKS for React Native OTA updates.

## Architecture

```
Mobile App (react-native-code-push)
        │
        ▼
   Ingress (TLS)
        │
        ▼
  CodePush Server (AKS)
        │
        ├── Azure Blob Storage  (required — bundle + metadata)
        ├── Azure Cache for Redis (optional — install metrics)
        └── GitHub / Microsoft OAuth (required — admin login)
```

Microsoft retired hosted App Center CodePush on March 31, 2025. This repo packages the self-hosted server for Kubernetes.

## Prerequisites

| Requirement | Notes |
|-------------|-------|
| Azure subscription | With permissions to create RG, AKS, Storage, ACR |
| [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/install-azure-cli) | `az login` |
| [kubectl](https://kubernetes.io/docs/tasks/tools/) | Cluster access |
| [Docker](https://docs.docker.com/get-docker/) | Build container image |
| Domain name | For HTTPS and OAuth callbacks |
| OAuth app | GitHub and/or Microsoft Entra |

## Quick start

### 1. Create Azure infrastructure

```bash
chmod +x scripts/*.sh

# Customize names (ACR and storage must be globally unique)
export RESOURCE_GROUP=codepush-rg
export AKS_NAME=codepush-aks
export ACR_NAME=youruniqueacrname
export STORAGE_NAME=youruniquestorage

./scripts/setup-azure.sh
```

This creates:

- Resource group
- Azure Storage account (Blob — required by CodePush)
- Azure Container Registry (ACR)
- AKS cluster (ACR attached)
- Azure Cache for Redis (optional, for metrics)

### 2. Connect to AKS

```bash
az aks get-credentials --resource-group codepush-rg --name codepush-aks
kubectl get nodes
```

### 3. Install Ingress + cert-manager (recommended)

**NGINX Ingress:**

```bash
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update
helm install ingress-nginx ingress-nginx/ingress-nginx \
  --namespace ingress-nginx --create-namespace
```

**cert-manager (Let's Encrypt TLS):**

```bash
helm repo add jetstack https://charts.jetstack.io
helm install cert-manager jetstack/cert-manager \
  --namespace cert-manager --create-namespace \
  --set crds.enabled=true

# Create a ClusterIssuer (replace email and domain)
kubectl apply -f - <<'EOF'
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt-prod
spec:
  acme:
    server: https://acme-v02.api.letsencrypt.org/directory
    email: you@example.com
    privateKeySecretRef:
      name: letsencrypt-prod
    solvers:
      - http01:
          ingress:
            class: nginx
EOF
```

Point DNS `codepush.example.com` to the Ingress external IP:

```bash
kubectl get svc -n ingress-nginx ingress-nginx-controller
```

### 4. Configure OAuth

CodePush requires at least one identity provider.

**GitHub OAuth** — https://github.com/settings/developers → New OAuth App

| Field | Value |
|-------|-------|
| Homepage URL | `https://codepush.example.com` |
| Authorization callback URL | `https://codepush.example.com/auth/callback/github` |

**Microsoft OAuth** — [Register an app](https://learn.microsoft.com/en-us/entra/identity-platform/quickstart-register-app)

Redirect URIs (add the ones you need):

- Personal: `https://codepush.example.com/auth/callback/microsoft`
- Work: `https://codepush.example.com/auth/callback/azure-ad`

### 5. Configure Kubernetes secrets and config

Edit `k8s/configmap.yaml`:

```yaml
SERVER_URL: "https://codepush.example.com"
AZURE_STORAGE_ACCOUNT: "youruniquestorage"
REDIS_HOST: "your-redis.redis.cache.windows.net"   # optional
REDIS_PORT: "6380"
```

Create secrets:

```bash
cp k8s/secret.yaml.example k8s/secret.yaml
# Edit k8s/secret.yaml with storage key, OAuth credentials, Redis key
```

Edit `k8s/ingress.yaml` — replace `codepush.example.com` with your domain.

Edit `k8s/deployment.yaml` — set your ACR image path.

### 6. Build and deploy

```bash
export ACR_NAME=youruniqueacrname
./scripts/deploy.sh
```

Verify:

```bash
kubectl get pods,svc,ingress -n codepush
kubectl logs -n codepush -l app=codepush-server -f
curl -I https://codepush.example.com
```

### 7. Install CLI and register

```bash
npm install -g code-push-standalone
# Or build from https://github.com/microsoft/code-push-server/tree/main/cli

code-push-standalone register https://codepush.example.com
code-push-standalone login https://codepush.example.com
code-push-standalone app add MyApp-Android android react-native
code-push-standalone app add MyApp-iOS ios react-native
```

### 8. Point your React Native app to your server

**Android** — `android/app/src/main/res/values/strings.xml`:

```xml
<string moduleConfig="true" name="CodePushServerUrl">https://codepush.example.com</string>
```

**iOS** — `ios/YourApp/Info.plist`:

```xml
<key>CodePushServerURL</key>
<string>https://codepush.example.com</string>
```

## Repository layout

```
.
├── Dockerfile                 # Production image (Azure Blob Storage)
├── k8s/
│   ├── namespace.yaml
│   ├── configmap.yaml
│   ├── secret.yaml.example
│   ├── deployment.yaml
│   ├── service.yaml
│   └── ingress.yaml
└── scripts/
    ├── setup-azure.sh         # Create Azure resources
    └── deploy.sh              # Build, push, deploy
```

## Environment variables

| Variable | Required | Description |
|----------|----------|-------------|
| `SERVER_URL` | Yes | Public HTTPS URL |
| `AZURE_STORAGE_ACCOUNT` | Yes | Storage account name |
| `AZURE_STORAGE_ACCESS_KEY` | Yes* | Storage key (*or Key Vault) |
| `GITHUB_CLIENT_ID/SECRET` | One of | GitHub OAuth |
| `MICROSOFT_CLIENT_ID/SECRET` | One of | Microsoft OAuth |
| `REDIS_HOST/PORT/KEY` | No | Install metrics |

Full list: [ENVIRONMENT.md](https://github.com/microsoft/code-push-server/blob/main/api/ENVIRONMENT.md)

## Production tips

1. **Use Azure Cache for Redis** — required for install metrics in the CLI.
2. **Restrict storage access** — default storage ACLs are permissive; tighten in Azure Portal.
3. **Enable `ENABLE_PACKAGE_DIFFING=true`** — smaller update payloads (more CPU).
4. **Horizontal scaling** — `replicas: 2+` works; state lives in Azure Storage/Redis.
5. **Managed identity (advanced)** — replace storage access keys with [Workload Identity](https://learn.microsoft.com/en-us/azure/aks/workload-identity-overview) and Key Vault.
6. **Backups** — back up Azure Storage tables/blobs regularly.

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| Pod CrashLoopBackOff | `kubectl logs -n codepush -l app=codepush-server` — usually missing env vars |
| OAuth redirect error | Callback URLs must exactly match `SERVER_URL` + `/auth/callback/...` |
| Upload fails | Increase `nginx.ingress.kubernetes.io/proxy-body-size` (default 200m in ingress) |
| Metrics not working | Set `REDIS_HOST`, `REDIS_PORT=6380`, `REDIS_KEY` |

## References

- [Microsoft CodePush Server](https://github.com/microsoft/code-push-server)
- [react-native-code-push SDK](https://github.com/microsoft/react-native-code-push)
- [CodePush CLI](https://github.com/microsoft/code-push-server/tree/main/cli)
