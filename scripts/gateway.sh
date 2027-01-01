#!/usr/bin/env bash
set -euo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf
fail() { echo "$1" >&2; exit 1; }
(( $# > 0 )) || fail "Configure tls_certificates and run make gateway-tls first."
: "${API_HOST:?Missing master IP}"

export HUBBLE_LISTENER=${HUBBLE_LISTENER:-$1}
HUBBLE_HOST=""
redirect_hosts=""

gateway=$(cat <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: shared-gateway
  namespace: ingress
spec:
  gatewayClassName: cilium
  infrastructure:
    annotations:
      kube-vip.io/loadbalancerIPs: "192.168.178.200"
  listeners:
    - name: http
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: Same
EOF
)
declare -A hosts=()
for name in "$@"; do
  [[ $name =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || fail "Invalid listener name: $name"
  kubectl -n ingress wait --for=condition=Ready "externalsecret/$name" --timeout=60s
  # Read only the public leaf certificate. Never infer dots from hyphens in the name.
  sans=$(kubectl -n ingress get secret "$name" -o 'jsonpath={.data.tls\.crt}' |
    base64 -d | openssl x509 -noout -ext subjectAltName -checkend 0)
  host=$(printf '%s\n' "$sans" | tr ',' '\n' | sed -n 's/^[[:space:]]*DNS:\(\*\.[^[:space:]]*\).*$/\1/p')
  [[ $host =~ ^\*\.[a-z0-9.-]+$ ]] || fail "Expected one wildcard DNS SAN in $name"
  [[ -z ${hosts[$host]:-} ]] || fail "Duplicate wildcard hostname: $host"
  hosts[$host]=$name
  redirect_hosts+="    - \"$host\""$'\n'
  if [[ $name == "$HUBBLE_LISTENER" ]]; then
    HUBBLE_HOST="hubble.${host#*.}"
  fi
  gateway+=$'\n'$(cat <<EOF
    - name: $name
      protocol: HTTPS
      port: 443
      hostname: "$host"
      tls:
        mode: Terminate
        certificateRefs:
          - kind: Secret
            name: $name
      allowedRoutes:
        namespaces:
          from: Selector
          selector:
            matchLabels:
              gateway-access: "true"
EOF
)
done
[[ -n $HUBBLE_HOST ]] || fail "hubble_listener must name a certificate in tls_certificates"
export HUBBLE_HOST
kubectl -n kube-system get service hubble-ui >/dev/null

version=$(helm list -n kube-system --filter '^cilium$' -o json |
  python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["chart"].removeprefix("cilium-"))')
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Unexpected Cilium chart version: $version"
crds=v1.6.3
installed=$(kubectl get crd gateways.gateway.networking.k8s.io --ignore-not-found \
  -o 'jsonpath={.metadata.annotations.gateway\.networking\.k8s\.io/bundle-version}')
if [[ -n $installed && $installed != "$crds" ]]; then
  fail "Found Gateway API $installed. Review CRD compatibility with $crds before continuing."
fi
kubectl apply --server-side -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/$crds/standard-install.yaml"
kubectl wait --for=condition=Established --timeout=90s \
  crd/{gatewayclasses,gateways,httproutes,grpcroutes,referencegrants,backendtlspolicies,tlsroutes}.gateway.networking.k8s.io

settings=$(kubectl -n kube-system get configmap cilium-config \
  -o 'jsonpath={.data.enable-gateway-api}/{.data.kube-proxy-replacement}/{.data.enable-l7-proxy}')
if [[ $settings != true/true/true ]]; then
  echo "Enabling Cilium Gateway API and kube-proxy replacement. Active connections may reset."
  helm upgrade cilium cilium --repo https://helm.cilium.io --version "$version" \
    -n kube-system --reuse-values --set kubeProxyReplacement=true \
    --set-string k8sServiceHost="$API_HOST" --set-string k8sServicePort=6443 \
    --set l7Proxy=true --set gatewayAPI.enabled=true
  kubectl -n kube-system rollout restart deployment/cilium-operator daemonset/cilium
fi
kubectl -n kube-system rollout status daemonset/cilium --timeout=5m
kubectl -n kube-system rollout status deployment/cilium-operator --timeout=5m
cilium status --wait
kubectl wait --for=create gatewayclass/cilium --timeout=120s
kubectl wait --for=condition=Accepted gatewayclass/cilium --timeout=120s
kubectl label namespace ingress kube-system gateway-access=true --overwrite
if [[ -n $(kubectl get namespace netpollearning1 --ignore-not-found -o name) ]]; then
  kubectl label namespace netpollearning1 gateway-access=true --overwrite
fi
printf '%s\n' "$gateway" | kubectl apply -f -
gw=gateways.gateway.networking.k8s.io/shared-gateway
gateway_ready() {
  kubectl -n ingress get "$gw" -o json | python3 -c '
import json, sys
gateway = json.load(sys.stdin)
status = gateway.get("status", {})
generation = gateway["metadata"]["generation"]
def ready(resource, required):
    return required <= {c["type"] for c in resource.get("conditions", [])
                        if c["status"] == "True" and c.get("observedGeneration") == generation}
listeners = {item["name"]: item for item in status.get("listeners", [])}
sys.exit(0 if status.get("addresses") and ready(status, {"Accepted", "Programmed"})
         and all(ready(listeners.get(item["name"], {}), {"Accepted", "ResolvedRefs"})
                 for item in gateway["spec"]["listeners"]) else 1)'
}
deadline=$((SECONDS + 180))
until gateway_ready; do
  if (( SECONDS < deadline )); then
    sleep 3
    continue
  fi
  kubectl -n ingress describe "$gw"
  exit 1
done
kubectl -n ingress get "$gw" -o wide

export REDIRECT_HOSTS=${redirect_hosts%$'\n'}
envsubst '${REDIRECT_HOSTS}' < /vagrant/manifests/gateway/redirect.yml.tpl | kubectl apply -f -
envsubst '${HUBBLE_HOST} ${HUBBLE_LISTENER}' < /vagrant/manifests/hubble/httproute.yml.tpl | kubectl apply -f -

wait_route() {
  local namespace=$1 route=httproute/$2 condition
  for condition in Accepted ResolvedRefs; do
    kubectl -n "$namespace" wait --timeout=90s \
      --for="jsonpath={.status.parents[0].conditions[?(@.type=='$condition')].status}=True" "$route" || {
      kubectl -n "$namespace" describe "$route"
      return 1
    }
  done
}
wait_route ingress http-to-https
wait_route kube-system hubble-ui
echo "Hubble URL once DNS points to the Gateway: https://$HUBBLE_HOST"
