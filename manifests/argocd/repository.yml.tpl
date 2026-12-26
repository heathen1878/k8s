apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: gitops-repository
  namespace: argocd
spec:
  refreshInterval: 1h
  secretStoreRef:
    kind: ClusterSecretStore
    name: azure-key-vault
  target:
    name: gitops-repository
    creationPolicy: Owner
    template:
      engineVersion: v2
      type: Opaque
      metadata:
        labels:
          argocd.argoproj.io/secret-type: repository
      data:
        type: git
        url: "${GITOPS_REPOSITORY}"
        githubAppID: "${GITHUB_APP_ID}"
        githubAppInstallationID: "${GITHUB_INSTALLATION_ID}"
        githubAppPrivateKey: '{{ .privateKey }}'
  data:
    - secretKey: privateKey
      remoteRef:
        key: "secret/${GITHUB_KEY_SECRET}"
