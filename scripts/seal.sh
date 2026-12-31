#!/usr/bin/env bash
# Encrypts a secret with the public key of the cluster and writes it where
# Argo CD will find it. Only the controller in the cluster can decrypt it,
# so the result is safe to commit.
#
#   scripts/seal.sh <name> <namespace> key=value [key=value ...]
#   scripts/seal.sh grafana-admin monitoring admin-user=admin admin-password="$(openssl rand -base64 24)"
set -euo pipefail

if [ "$#" -lt 3 ]; then
  sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
  exit 1
fi

name="$1"
namespace="$2"
shift 2
out="$(dirname "$0")/../clusters/${CLUSTER:-lab}/secrets/${name}.sealed.yaml"

args=()
for pair in "$@"; do
  args+=("--from-literal=${pair}")
done

kubectl create secret generic "$name" --namespace "$namespace" "${args[@]}" \
  --dry-run=client -o yaml |
  kubeseal --format yaml \
    --controller-namespace kube-system \
    --controller-name sealed-secrets-controller >"$out"

echo "wrote ${out#"$(dirname "$0")"/../}"
