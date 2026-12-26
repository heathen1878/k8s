apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: hubble-ui
  namespace: kube-system
spec:
  parentRefs:
    - name: shared-gateway
      namespace: ingress
      sectionName: "${HUBBLE_LISTENER}"
  hostnames:
    - "${HUBBLE_HOST}"
  rules:
    - backendRefs:
        - name: hubble-ui
          port: 80
