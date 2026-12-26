# Kubernetes

## Overview

## Usage

```shell
make help
```

![](assets/help.png)

To create the Kubernetes Cluster run...

Generate a service account key for Azure AD Workload Identity - see v1.1.0.
Copy
`vagrant/vagrant_config.yaml.example` to `vagrant/vagrant_config.yaml` if you
don't already have one. Set the node addresses, OIDC issuer and
`azure.tenant_id` before building. The local YAML is ignored by Git.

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
Only `external-secrets` and `ingress` can use it. Restrict who can create
ExternalSecrets in either namespace since they can request any secret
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
