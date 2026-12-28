# Kubernetes

## Overview

This repo contains the code to build out a Kubernetes Cluster using Virtual Box and Vagrant. 

## Usage

### Configuration

Copy `vagrant/vagrant_config.yaml.example` to `vagrant/vagrant_config.yaml` if you don't already have one. Then set the following: 

- node ip
- oidc issuer url - this is the storage account detailed in version 1.1.0
- azure tenant id
- azure external secrets client id - this is the managed identity detailed in version 1.2.0
- azure external secrets vault name - this is the key vault detailed in version 1.2.0
- tls certificates - this is detailed in version 1.2.0
- hubble url - used to access the hubble ui for networking and security observability
- 

```shell
make help
```

![](assets/help.png)

To create the Kubernetes Cluster run...

Generate a service account key for Azure AD Workload Identity - see v1.1.0


```shell
make build
```

### External Secrets and Azure Key Vault

After building, set `azure.external_secrets.client_id` to the managed
identity's application (client) ID and `azure.external_secrets.vault_name`
to the vault name alone (Azure public cloud). Keep credentials, certificate
contents and private keys out of both YAML files. The local file can be
visible to Vagrant guests and the identifiers will be visible in Kubernetes.

Configure a federated credential on that identity with the exact
`oidc.issuer_url` used by the cluster, subject
`system:serviceaccount:external-secrets:external-secrets` and audience
`api://AzureADTokenExchange`. For TLS, the identity needs read access to
the certificate's backing secret and the private key must be exportable.

Vagrant passes the identifiers to named shell provisioners on the running
`k8s-master` VM. They use the guest's admin kubeconfig and install Helm
there if missing. The rest of `make build` still uses host Helm and kubectl.

```shell
make external-secrets
kubectl get clustersecretstore azure-key-vault
```

This installs External Secrets Operator and creates a ClusterSecretStore.
Only `external-secrets`, `ingress` and `argocd` can use it. Restrict who can
create ExternalSecrets in these namespaces since they can request any secret
readable by the identity. Use `kind: ClusterSecretStore` in `secretStoreRef`.
Rerun the target to apply changes. A Ready store does not verify access to
a specific certificate. Certificate sync and the HTTPS listener are separate steps.

After upgrading from the old ingress SecretStore, verify the cluster store is
Ready and migrate any consumers before removing the unused bootstrap resources.

```shell
kubectl -n ingress delete secretstore/azure-key-vault rolebinding/external-secrets-token role/external-secrets-token serviceaccount/azure-key-vault --ignore-not-found
```

### Sync Gateway certificates

Set the top-level `tls_certificates` list in your local Vagrant YAML to the
Key Vault certificate names, as shown in the example. Then run

```shell
make gateway-tls
kubectl -n ingress get externalsecrets
```

Each name identifies an ExternalSecret and its matching TLS Secret in
`ingress`. The operator reads the latest backing secret hourly and extracts
the chain and key from a base64 PFX or a PEM bundle with a PKCS#8 key.
The target waits for sync without printing secret values. It does not change
listeners. Removing a name from YAML leaves existing resources in place.

### Deploy the shared Cilium Gateway

After `make gateway-tls`, run the following during a maintenance window.
Enabling kube-proxy replacement on an existing cluster can reset active
connections. The target leaves kube-proxy and NGINX installed.

```shell
make gateway
kubectl -n ingress describe gateway shared-gateway
```

The master checks for one distinct wildcard DNS SAN per certificate, installs
the Gateway API v1.6.3 standard CRDs for Cilium 1.20 and enables Gateway API
using the installed Cilium chart version and existing Helm values. Confirm
compatibility first if you use a different Cilium release.

The Gateway listens on HTTP port 80 and terminates HTTPS on port 443 for
each wildcard. The target waits for listener readiness and a LoadBalancer
address from kube-vip. Port 80 accepts routes only from `ingress`. A shared
HTTPRoute redirects requests for the configured wildcard domains to HTTPS
with a 301, preserving the hostname, path and query string.

The Hubble HTTPRoute sends HTTPS requests for `hubble.<wildcard-domain>`
to `kube-system/hubble-ui` on port 80. Set `hubble_listener` in the local
YAML to the desired certificate name. It defaults to the first entry in
`tls_certificates`. Keep access to Hubble restricted to trusted clients.
TLS does not add login protection. NGINX and DNS are unchanged.

Test before updating DNS by substituting the hostname printed by the target.

```shell
ip=$(kubectl -n ingress get gateway shared-gateway -o jsonpath='{.status.addresses[0].value}')
host=hubble.example.com
curl -I --resolve "$host:80:$ip" "http://$host/"
curl -I --resolve "$host:443:$ip" "https://$host/"
kubectl get httproutes -A
```

### Add an application

HTTPS listeners accept HTTPRoutes from namespaces labelled
`gateway-access=true`. The target labels `ingress`, `kube-system` and, if
present, `netpollearning1`. Only grant access to trusted namespaces since
they can claim hostnames on any shared HTTPS listener.

```shell
kubectl label namespace grafana gateway-access=true --overwrite
```

Use `manifests/hubble/httproute.yml.tpl` as a model. Put the HTTPRoute in
the application's namespace, select the certificate name as `sectionName`
and set the hostname and backend Service name and port. Keep the parent
`shared-gateway` in `ingress`. Apply the rendered route and point its DNS
record (or a wildcard record) at the Gateway IP.

### Bootstrap Argo CD

Run `make argocd` separately after the Gateway is ready. The target uses
the Hubble wildcard listener by default. To use another one, set
`argocd_listener` to its certificate name in the local Vagrant YAML.
Ensure the printed hostname resolves to the Gateway address through your
internal DNS. Restrict access to trusted clients. The Gateway terminates TLS
and forwards HTTP to the Argo CD ClusterIP Service.

```shell
make argocd
kubectl -n argocd get pods,httproutes
argocd admin initial-password -n argocd
```

The last command requires the Argo CD CLI. Alternatively, retrieve the
initial password in a private Bash terminal with
`kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo`.
Sign in as `admin` at the HTTPS URL printed by the target, change the password
under User Info, then delete the initial password with
`kubectl -n argocd delete secret argocd-initial-admin-secret`.
Use `--grpc-web` with the Argo CD CLI through this HTTPRoute.

### Connect the GitOps repository

Install the GitHub App on the intended repository with read-only Contents
permission. Store the raw multiline PEM in Key Vault as a secret. Set
`argocd.github` in your local Vagrant YAML following the example. Supply the
HTTPS clone URL ending in `.git`, numeric App ID and installation ID, and
the Key Vault secret name. Keep the private key out of both YAML files.

```shell
make external-secrets  # once to apply the updated namespace allowlist
make argocd-repository
kubectl -n argocd get externalsecret gitops-repository
```

The operator refreshes the repository Secret hourly. Check **Settings →
Repositories** in Argo CD for a **Successful** connection. ExternalSecret
readiness only confirms the Kubernetes Secret sync. The registration applies
to the repository as a whole. The branch is for future Application or
ApplicationSet configuration. This step does not deploy applications.

### Restarting the lab

If you already have a cluster built and shut it down to power down your lab for instance...run 

```shell
vboxmanage startvm "k8s-master" --type headless
vboxmanage startvm "k8s-worker1" --type headless
vboxmanage startvm "k8s-worker2" --type headless
```

Turning off your cluster gracefully...

```shell
VBoxManage controlvm "k8s-worker2" acpipowerbutton
VBoxManage controlvm "k8s-worker1" acpipowerbutton
VBoxManage controlvm "k8s-master" acpipowerbutton
```

## Versions

### v1.0.0

This repo contains the code to build a K8s cluster using Vagrant.

The cluster comprises of....
 - 3 nodes; 1 node runs all control plane components and 2 worker nodes
 - CNI uses flannel
 - Kube VIP load balancer and kube VIP cloud controller
 - NGINX Ingress controller

```yaml
nodes:
  k8s-master:
    ip: 192.168.178.100
    role: master
  k8s-worker1:
    ip: 192.168.178.110
    role: worker
  k8s-worker2:
    ip: 192.168.178.111
    role: worker
```

### v1.1.0

Added Federated Identity functionality. 

This requires the steps documented [here](https://azure.github.io/azure-workload-identity/docs/introduction.html) are followed...but in summary

- Create a RSA key pair

```shell
# Generate a private key
openssl genrsa -out sa.key 2048

# Generate a public key from the private key
openssl rsa -in sa.key -pubout -out sa.pub
```

- Create a Storage Account with static website enabled - note the storage account static web endpoint and update vagrant/vagrant_config.yaml

```yaml
oidc:
  issuer_url: "https://storageaccount.z33.web.core.windows.net"
```

- Generate the discovery document
- Upload the discovery document to the `$web` container
  - .well-known/openid-configuration
- Generate a JWKS document

```shell
azwi jwks --public-keys sa.pub --output-file ./configuration/jwks.json
```

- Upload the JWKS document to the `$web` container
  - openid/v1/jwks

- Configure Kubenetes to use Federated Identity

*The RSA keys must reside in the manifests folder...the script will copy them into the correct location as defined in `kubeadm-config.yaml`.*

```yaml
apiVersion: kubeadm.k8s.io/v1beta3
kind: ClusterConfiguration
...
apiServer:
  extraArgs:
    service-account-signing-key-file: "/etc/kubernetes/pki/sa.key"
    service-account-key-file: "/etc/kubernetes/pki/sa.pub"
    ...
  ...
...
```

## Version 2.0.0

Updated the Network CNI to use Cilium - this is to learn about network policies
