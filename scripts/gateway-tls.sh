#!/usr/bin/env bash
set -euo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf

if (( $# == 0 )); then
  echo "Set tls_certificates in vagrant/vagrant_config.yaml" >&2
  exit 1
fi
resources=()
for name in "$@"; do
  if [[ ! $name =~ ^[a-z0-9]([a-z0-9-]{0,125}[a-z0-9])?$ ]]; then
    echo "Invalid certificate name in tls_certificates" >&2
    exit 1
  fi
  resources+=("externalsecret/$name")
done

kubectl wait --for=condition=Ready clustersecretstore/azure-key-vault --timeout=60s
kubectl create namespace ingress --dry-run=client -o yaml | kubectl apply -f -
for name in "$@"; do
  kubectl apply -f - <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: $name
  namespace: ingress
spec:
  refreshInterval: 1h
  secretStoreRef:
    kind: ClusterSecretStore
    name: azure-key-vault
  target:
    name: $name
    creationPolicy: Owner
    template:
      engineVersion: v2
      type: kubernetes.io/tls
      data:
        tls.crt: '{{ if contains "-----BEGIN" .bundle }}{{ .bundle | filterPEM "CERTIFICATE" }}{{ else }}{{ .bundle | b64dec | pkcs12cert }}{{ end }}'
        tls.key: '{{ if contains "-----BEGIN" .bundle }}{{ .bundle | filterPEM "PRIVATE KEY" }}{{ else }}{{ .bundle | b64dec | pkcs12key }}{{ end }}'
  data:
    - secretKey: bundle
      remoteRef:
        key: secret/$name
EOF
done

if ! kubectl -n ingress wait --for=condition=Ready --timeout=180s "${resources[@]}"; then
  kubectl -n ingress get "${resources[@]}"
  exit 1
fi
kubectl -n ingress get secrets "$@" -o custom-columns=NAME:.metadata.name,TYPE:.type
