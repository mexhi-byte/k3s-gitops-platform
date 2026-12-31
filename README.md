# k3s-gitops-platform

[![ci](https://github.com/mexhi-byte/k3s-gitops-platform/actions/workflows/ci.yml/badge.svg)](https://github.com/mexhi-byte/k3s-gitops-platform/actions/workflows/ci.yml)

A k3s cluster where git is the only way in. Argo CD reads this repository and
installs everything: the ingress controller, certificates, secrets, monitoring
and the applications. Nothing is installed with `kubectl apply` or
`helm install` by hand, except Argo CD itself, once.

![All applications synced in Argo CD](docs/argocd-applications.png)

## What it does

| Need | How it is solved |
|---|---|
| Deploy from git | Argo CD, app-of-apps pattern, automatic sync with self-heal and prune |
| Install order | Sync waves, with a health check so each wave waits for the one before |
| Packaging | Helm: upstream charts with pinned versions, plus an own chart ([`charts/demo-app`](charts/demo-app)) |
| Ingress | Traefik, HTTP redirected to HTTPS |
| Certificates | cert-manager with a private CA for internal names; Let's Encrypt DNS-01 as a ready example |
| Secrets in git | Sealed Secrets: encrypted in the repository, decrypted only inside the cluster |
| Who may deploy what | Two Argo CD projects: `platform` (cluster-wide) and `workloads` (own namespaces only) |
| Monitoring | Deployed from [k8s-monitoring-stack](https://github.com/mexhi-byte/k8s-monitoring-stack) |

## How it fits together

    bootstrap/install.sh          installs Argo CD, applies bootstrap/root-app.yaml
            |
            v
    root application  ------->  clusters/lab/apps/*.yaml   (one file = one Application)
                                        |
      wave 0   prometheus-operator-crds      CRDs first, so every chart can ship monitors
      wave 1   cert-manager, sealed-secrets
      wave 2   traefik, issuers, secrets
      wave 3   argocd (manages itself), kube-prometheus-stack, loki, alloy
      wave 4   monitoring-extras             dashboards and alert rules
      wave 5   demo-app                      the workload

Layout:

    bootstrap/               the one manual step
    clusters/lab/
      apps/                  Argo CD Applications and projects
      values/                Helm values for this cluster, one file per chart
      issuers/               certificate authority and ClusterIssuer
      secrets/               namespaces and SealedSecrets
      examples/              Let's Encrypt issuer, not applied
    charts/demo-app/         own Helm chart
    scripts/seal.sh          encrypt a secret for the cluster

A second cluster is a second folder under `clusters/` with its own values.

## Design decisions

**Chart versions are pinned.** Every upstream chart has an exact
`targetRevision`. An upgrade is a pull request that changes one line, and a
rollback is a revert.

**Values live in git, charts stay upstream.** Applications use two sources:
the chart from its own repository and a values file from this one. No chart
is copied into the repository.

**Argo CD manages itself.** The Helm release from the bootstrap script is
adopted by the `argocd` Application. It never prunes its own resources, so a
mistake in git cannot delete the tool that would repair it.

**Sync waves really wait.** Out of the box Argo CD treats a child Application
as healthy as soon as it exists. A health check in
[`values/argocd.yaml`](clusters/lab/values/argocd.yaml) makes the root
application wait until each wave is healthy before it starts the next.

**CRDs are installed first, on their own.** With the Prometheus Operator CRDs
in wave 0, Traefik, cert-manager and Argo CD can create their ServiceMonitors
on the first sync instead of failing and retrying.

**Workloads get less trust.** The `workloads` project can only deploy from
this repository into `demo*` namespaces and cannot create cluster-wide
resources.

## The demo-app chart

A small chart written to show what a service needs before it is ready for
production, not only a Deployment and a Service:

- rolling update with `maxUnavailable: 0`, startup, liveness and readiness probes
- non-root, read-only root filesystem, all capabilities dropped, no API token mounted
- resource requests and limits, HorizontalPodAutoscaler, PodDisruptionBudget,
  spread over nodes
- Ingress with a certificate issued by cert-manager
- environment from a Secret that arrives as a SealedSecret
- ServiceMonitor and its own alert rules (error rate, slow responses), because
  the team that owns a service owns its alerts
- `helm test` hook

## Secrets

A plain Secret never reaches git. CI fails if one is committed.

    scripts/seal.sh grafana-admin monitoring \
      admin-user=admin admin-password="$(openssl rand -base64 24)"
    git add clusters/lab/secrets && git commit -m "Rotate Grafana password" && git push

`kubeseal` encrypts with the public key of the controller. The file in
[`clusters/lab/secrets`](clusters/lab/secrets) can only be decrypted by that
one cluster, and only into the namespace it was sealed for.

The sealed files in this repository belong to the test cluster. On a new
cluster, seal your own. Back up the controller key
(`kubectl -n kube-system get secret -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml`)
somewhere safe: without it the sealed files cannot be opened after a rebuild.

## Certificates

Names under `lab.home.arpa` are not on the public internet, so Let's Encrypt
cannot check them. The cluster runs its own CA instead
([`issuers/ca.yaml`](clusters/lab/issuers/ca.yaml)): a self-signed issuer
signs a root certificate, and the `lab-ca` issuer signs a certificate for
every Ingress that asks with one annotation:

    cert-manager.io/cluster-issuer: lab-ca

Trust the CA once on your machine and every service in the lab has a valid
certificate:

    kubectl -n cert-manager get secret lab-root-ca -o jsonpath='{.data.ca\.crt}' | base64 -d > lab-ca.crt

For a public domain, [`examples/letsencrypt-dns01.yaml`](clusters/lab/examples/letsencrypt-dns01.yaml)
has a Let's Encrypt issuer with a Cloudflare DNS-01 challenge.

## Run it

Needs a k3s cluster started with `--disable=traefik`, plus `kubectl` and `helm`.

    export KUBECONFIG=/path/to/kubeconfig
    bootstrap/install.sh
    kubectl -n argocd get applications -w

Point the three names at a node address (DNS or `/etc/hosts`):

    <node-ip>  argocd.lab.home.arpa grafana.lab.home.arpa demo.lab.home.arpa

To use your own fork, change the repository URL in `bootstrap/root-app.yaml`
and `clusters/lab/apps/`.

## Verified

Tested on a three-node k3s v1.36.8 cluster:

    $ kubectl -n argocd get applications
    NAME                       SYNC STATUS   HEALTH STATUS
    alloy                      Synced        Healthy
    argocd                     Synced        Healthy
    cert-manager               Synced        Healthy
    demo-app                   Synced        Healthy
    issuers                    Synced        Healthy
    kube-prometheus-stack      Synced        Healthy
    loki                       Synced        Healthy
    monitoring-extras          Synced        Healthy
    prometheus-operator-crds   Synced        Healthy
    root                       Synced        Healthy
    sealed-secrets             Synced        Healthy
    secrets                    Synced        Healthy
    traefik                    Synced        Healthy

    $ kubectl get certificate -A
    NAMESPACE      NAME                READY   SECRET
    argocd         argocd-server-tls   True    argocd-server-tls
    cert-manager   lab-root-ca         True    lab-root-ca
    demo           demo-app-tls        True    demo-app-tls
    monitoring     grafana-tls         True    grafana-tls

    $ curl --cacert lab-ca.crt https://demo.lab.home.arpa/
    { "version": "7.1.0", "message": "Deployed by Argo CD from git", ... }

    $ curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' http://demo.lab.home.arpa/
    301 https://demo.lab.home.arpa/

From an empty cluster to everything healthy takes about eight minutes, with
one command and one `git push` for the secrets.

![The root application and its children](docs/argocd-root-app.png)

## CI

Every push: YAML lint, `helm lint`, the rendered chart and all cluster
manifests validated against the Kubernetes and CRD schemas, a check that no
plain Secret is committed, and `shellcheck` on the scripts.
