#!/usr/bin/env bash
# Installs Argo CD and hands the cluster over to git.
# Run once against a new cluster:  KUBECONFIG=./kubeconfig bootstrap/install.sh
set -euo pipefail

cd "$(dirname "$0")/.."
ARGOCD_CHART_VERSION="10.21.2" # keep equal to clusters/lab/apps/30-argocd.yaml
CLUSTER="${CLUSTER:-lab}"

echo "==> cluster: $(kubectl config current-context)"
kubectl get nodes

echo "==> installing Argo CD ${ARGOCD_CHART_VERSION}"
helm upgrade --install argocd argo-cd \
  --repo https://argoproj.github.io/argo-helm \
  --version "$ARGOCD_CHART_VERSION" \
  --namespace argocd --create-namespace \
  --values "clusters/${CLUSTER}/values/argocd.yaml" \
  --wait --timeout 10m

echo "==> applying the root application"
kubectl apply -f bootstrap/root-app.yaml

cat <<MSG

Argo CD now installs everything under clusters/${CLUSTER}/apps.
Watch it:      kubectl -n argocd get applications -w
Admin password: kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
MSG
