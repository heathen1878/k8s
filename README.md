# Kubernetes

## Overview

## Usage

```shell
make help
```

![](assets/help.png)

To create the Kubernetes Cluster run...

Generate a service account key for Azure AD Workload Identity - see v1.1.0

```shell
make build
```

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
  issuer_url: "https://storageaccount.z33.web.core.windows.net/"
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
