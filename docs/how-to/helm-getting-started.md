# Helm: Getting started

## Prerequisites

- A running Kubernetes cluster (1.24+)
- [Helm](https://helm.sh/docs/intro/install/) 3.x
- [kubectl](https://kubernetes.io/docs/tasks/tools/) configured to access your
  cluster

## Installation

1. Create a `values-local.yaml` file with your deployment settings. At minimum,
   you must configure:

   ```yaml
   zulip:
     environment:
       SETTING_EXTERNAL_HOST: zulip.example.com
       SETTING_ZULIP_ADMINISTRATOR: "admin@example.com"
       SECRETS_secret_key: "replace-with-a-secure-secret-key"
   ```

   You should also set passwords for the dependency services:

   ```yaml
   memcached:
     auth:
       password: "replace-with-secure-password"
   rabbitmq:
     auth:
       password: "replace-with-secure-password"
       erlangCookie: "replace-with-secure-cookie"
   redis:
     auth:
       password: "replace-with-secure-password"
   postgresql:
     auth:
       postgresPassword: "replace-with-secure-password"
       password: "replace-with-secure-password"
   ```

   For a new installation, also select PostgreSQL 18, by adding these
   values under `postgresql`:

   ```yaml
   postgresql:
     image:
       registry: ghcr.io
       tag: 18
     primary:
       containerSecurityContext:
         runAsUser: 999
         runAsGroup: 999
       resourcesPreset: small
   ```

   Without them, the chart installs PostgreSQL 14, which the PostgreSQL
   project no longer supports. It is only the default so that existing
   installations can {ref}`upgrade <helm-upgrading-postgresql>` when it
   suits them.

   See {doc}`helm-settings` for more configuration options, and
   [`values-local.yaml.example`](https://github.com/zulip/docker-zulip/blob/main/helm/zulip/values-local.yaml.example)
   for a starting template.

1. Install the chart from GHCR:

   ```bash
   helm install zulip oci://ghcr.io/zulip/helm-charts/zulip -f values-local.yaml
   ```

   Zulip takes several minutes to start up on first boot. You can watch the pod
   status with:

   ```bash
   kubectl get pods -w
   ```

   ```{note}
   The bundled RabbitMQ runs as a Kubernetes-native clustered deployment:
   each node queries the Kubernetes API (through its ServiceAccount RBAC)
   for its peers and resolves its own `*.svc.cluster.local` headless DNS
   name. On hardened clusters this can stop it from starting — for example
   a default-deny NetworkPolicy blocking the API server, restricted RBAC, a
   non-default cluster domain, or a memory limit too low for the Erlang VM.
   If the RabbitMQ pod never becomes ready, point Zulip at an
   {ref}`external RabbitMQ server <helm-external-rabbitmq>` instead.
   ```

1. Once the pod is ready, generate a link to create your first organization:

   ```bash
   kubectl exec zulip-0 -c zulip -- \
       runuser -u zulip -- \
       /home/zulip/deployments/current/manage.py \
       generate_realm_creation_link
   ```

1. If you have configured an {doc}`Ingress <helm-ssl>`, open the link in a
   browser. Otherwise, you can use `kubectl port-forward` to access the server
   locally:

   ```bash
   kubectl port-forward svc/zulip 8080:80
   ```

   Then visit `http://localhost:8080` in your browser.

## Next steps

- {doc}`helm-settings` to configure Zulip's behavior.
- {doc}`helm-ssl` to set up TLS with an Ingress controller.
- Learn how to [get your organization
  started](https://zulip.com/help/moving-to-zulip) using Zulip at its best.

## Local development with Minikube

[Minikube](https://minikube.sigs.k8s.io/docs/) provides a local
single-node Kubernetes cluster for development. Zulip requires TLS
(or at least an Ingress) to function correctly, so a few extra setup
steps are needed.

1. Enable the Ingress addon:

   ```bash
   minikube addons enable ingress
   ```

1. Install [cert-manager](https://cert-manager.io/docs/installation/)
   to handle TLS certificates:

   ```bash
   kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.17.2/cert-manager.yaml
   ```

   Wait for the cert-manager pods to be ready:

   ```bash
   kubectl -n cert-manager wait --for=condition=Ready pods --all --timeout=120s
   ```

1. Create a `ClusterIssuer` that issues self-signed certificates:

   ```bash
   kubectl apply -f - <<'EOF'
   apiVersion: cert-manager.io/v1
   kind: ClusterIssuer
   metadata:
     name: selfsigned
   spec:
     selfSigned: {}
   EOF
   ```

1. Point a hostname at your Minikube IP. Add a line to `/etc/hosts`:

   ```text
   <minikube-ip>  zulip.local
   ```

   You can get the IP with `minikube ip`.

1. Follow the [installation steps above](#installation), setting
   `SETTING_EXTERNAL_HOST` to `zulip.local` and enabling the Ingress
   with the self-signed issuer:

   ```yaml
   zulip:
     environment:
       SETTING_EXTERNAL_HOST: zulip.local
   ingress:
     enabled: true
     className: nginx
     annotations:
       cert-manager.io/cluster-issuer: selfsigned
     hosts:
       - host: zulip.local
         paths:
           - path: /
     tls:
       - secretName: zulip-tls
         hosts:
           - zulip.local
   ```

   Then open `https://zulip.local` in your browser (accepting the
   self-signed certificate warning).

## See also

- {doc}`helm-commands`
- {doc}`/reference/environment-vars`
