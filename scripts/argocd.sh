#!/usr/bin/env bash
set -euo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf
: "${ARGOCD_LISTENER:?Set argocd_listener or configure the Hubble listener first}"
[[ $ARGOCD_LISTENER =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "Invalid argocd_listener" >&2; exit 1; }

kubectl -n ingress wait --for=condition=Programmed gateway/shared-gateway --timeout=90s
wildcard=$(kubectl -n ingress get gateway/shared-gateway \
  -o "jsonpath={.spec.listeners[?(@.name=='$ARGOCD_LISTENER')].hostname}")
if [[ ! $wildcard =~ ^\*\.[a-z0-9.-]+$ ]]; then
  echo "Expected a wildcard listener named $ARGOCD_LISTENER on ingress/shared-gateway" >&2
  exit 1
fi
export ARGOCD_HOST="argocd.${wildcard#*.}"

kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace argocd gateway-access=true --overwrite
envsubst '${ARGOCD_HOST} ${ARGOCD_LISTENER}' < /vagrant/manifests/argocd/values.yaml |
  helm upgrade --install argocd argo-cd --namespace argocd \
    --repo https://argoproj.github.io/argo-helm --version 10.20.14 \
    --values - --wait --timeout 10m

for condition in Accepted ResolvedRefs; do
  kubectl -n argocd wait httproutes.gateway.networking.k8s.io -l route-owner=argocd-server \
    --for="jsonpath={.status.parents[0].conditions[?(@.type=='$condition')].status}=True" \
    --timeout=90s || {
      kubectl -n argocd describe httproute
      exit 1
    }
done
echo "Argo CD URL: https://$ARGOCD_HOST"
