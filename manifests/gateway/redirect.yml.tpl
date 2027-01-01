apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: http-to-https
  namespace: ingress
spec:
  parentRefs:
    - name: shared-gateway
      sectionName: http
  hostnames:
${REDIRECT_HOSTS}
  rules:
    - filters:
        - type: RequestRedirect
          requestRedirect:
            scheme: https
            port: 443
            statusCode: 301
