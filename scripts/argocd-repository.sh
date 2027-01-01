#!/usr/bin/env bash
set -euo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf

invalid() {
  echo "Check argocd.github.$1 in vagrant/vagrant_config.yaml" >&2
  exit 1
}

[[ ${GITOPS_REPOSITORY:-} =~ ^https://github\.com/[A-Za-z0-9-]+/[A-Za-z0-9_.-]+\.git$ ]] || invalid repository
[[ ${GITHUB_APP_ID:-} =~ ^[1-9][0-9]*$ ]] || invalid app_id
[[ ${GITHUB_INSTALLATION_ID:-} =~ ^[1-9][0-9]*$ ]] || invalid installation_id
[[ ${GITHUB_KEY_SECRET:-} =~ ^[a-zA-Z0-9-]{1,127}$ ]] || invalid private_key_secret

kubectl -n argocd get deployment argocd-server >/dev/null
store=clustersecretstore/azure-key-vault
kubectl wait --for=condition=Ready "$store" --timeout=90s
namespaces=$(kubectl get "$store" -o 'jsonpath={.spec.conditions[*].namespaces[*]}')
if [[ " $namespaces " != *" argocd "* ]]; then
  echo "Run make external-secrets to apply the argocd namespace allowlist." >&2
  exit 1
fi

envsubst '${GITOPS_REPOSITORY} ${GITHUB_APP_ID} ${GITHUB_INSTALLATION_ID} ${GITHUB_KEY_SECRET}' \
  < /vagrant/manifests/argocd/repository.yml.tpl | kubectl apply -f -
if ! kubectl -n argocd wait --for=condition=Ready externalsecret/gitops-repository --timeout=120s; then
  kubectl -n argocd describe externalsecret gitops-repository
  exit 1
fi
echo "ExternalSecret ready. Verify the connection under Argo CD Settings > Repositories."
