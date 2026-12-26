#!/usr/bin/env bash
set -euo pipefail

config=vagrant/vagrant_config.yaml
guid='^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$'

fail() { echo "$1" >&2; exit 1; }
tenant=${AZURE_TENANT_ID:-}
[[ $tenant =~ $guid ]] || fail "Invalid azure.tenant_id in $config"

export KUBECONFIG=/etc/kubernetes/admin.conf
if ! command -v helm >/dev/null; then
  tmp=$(mktemp -d)
  trap 'rm -f "$tmp/helm.tar.gz"; rmdir "$tmp"' EXIT
  curl -fsSL https://get.helm.sh/helm-v4.3.3-linux-amd64.tar.gz -o "$tmp/helm.tar.gz"
  echo "6cdf79e68da335e67f615c89c9ff090ff4733dbfef5ee8fd5f93ffbdd7460656  $tmp/helm.tar.gz" | sha256sum -c -
  tar -xzf "$tmp/helm.tar.gz" -C /usr/local/bin --strip-components=1 linux-amd64/helm
fi

case ${1:-} in
  workload-identity)
    helm upgrade --install azwi-webhook workload-identity-webhook \
      --repo https://azure.github.io/azure-workload-identity/charts \
      --namespace azwi --create-namespace --wait --set-string "azureTenantID=$tenant"
    exit 0
    ;;
  external-secrets) ;;
  *) fail "Expected workload-identity or external-secrets" ;;
esac

client=${AZURE_CLIENT_ID:-}
vault=${AZURE_VAULT_NAME:-}
[[ $client =~ $guid ]] || fail "Invalid azure.external_secrets.client_id in $config"
[[ $vault =~ ^[a-zA-Z][a-zA-Z0-9-]{1,22}[a-zA-Z0-9]$ && $vault != *--* && $vault != your-vault-name ]] ||
  fail "Invalid azure.external_secrets.vault_name in $config"

helm upgrade --install external-secrets external-secrets \
  --repo https://charts.external-secrets.io --version 3.0.0 \
  --namespace external-secrets --create-namespace --wait \
  --set installCRDs=true --set rbac.serviceAccountTokenCreate=false \
  --set serviceAccount.name=external-secrets \
  --set-string "serviceAccount.annotations.azure\.workload\.identity/client-id=$client" \
  --set-string "serviceAccount.annotations.azure\.workload\.identity/tenant-id=$tenant"

kubectl apply -f /vagrant/manifests/external-secrets-rbac.yml
kubectl apply -f - <<EOF
apiVersion: external-secrets.io/v1
kind: ClusterSecretStore
metadata:
  name: azure-key-vault
spec:
  conditions:
    - namespaces:
        - external-secrets
        - ingress
        - argocd
  provider:
    azurekv:
      authType: WorkloadIdentity
      vaultUrl: "https://$vault.vault.azure.net"
      serviceAccountRef:
        name: external-secrets
        namespace: external-secrets
EOF
if ! kubectl wait --for=condition=Ready clustersecretstore/azure-key-vault --timeout=120s; then
  kubectl describe clustersecretstore azure-key-vault
  exit 1
fi
