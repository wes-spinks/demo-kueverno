#!/bin/bash
# Deploy Kyverno + GPUaaS policies + minimal Kueue resources for testing.
#
# Prerequisites:
#   - oc/kubectl authenticated to an OpenShift cluster
#   - Kueue operator installed (via OperatorHub)
#   - Helm 3 installed
#   - At least 1 GPU node (any type — T4 tested)
#
# Usage:
#   ./scripts/setup.sh

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"

echo "=== GPUaaS Kyverno Demo Setup ==="
echo ""

# Check prerequisites
if ! kubectl get nodes &>/dev/null; then
    echo "Error: Not connected to a Kubernetes cluster."
    echo "Run: oc login --token=... --server=..."
    exit 1
fi

if ! helm version --short &>/dev/null; then
    echo "Error: Helm not found. Install Helm 3 first."
    exit 1
fi

# Step 1: Install Kyverno
echo "--- Step 1: Installing Kyverno ---"
if kubectl get namespace kyverno &>/dev/null; then
    echo "  Kyverno namespace exists. Checking pods..."
    if kubectl get pods -n kyverno -l app.kubernetes.io/component=admission-controller --no-headers 2>/dev/null | grep -q Running; then
        echo "  Kyverno is already running. Skipping install."
    else
        echo "  Kyverno namespace exists but pods not healthy. Reinstalling..."
        helm uninstall kyverno -n kyverno --no-hooks 2>/dev/null || true
        kubectl delete namespace kyverno --wait=false 2>/dev/null || true
        sleep 5
        helm repo add kyverno https://kyverno.github.io/kyverno/ 2>/dev/null || true
        helm repo update
        helm install kyverno kyverno/kyverno -n kyverno --create-namespace \
            -f "$REPO_DIR/kyverno-policies/openshift-values.yaml" \
            --wait --timeout 5m
    fi
else
    helm repo add kyverno https://kyverno.github.io/kyverno/ 2>/dev/null || true
    helm repo update
    helm install kyverno kyverno/kyverno -n kyverno --create-namespace \
        -f "$REPO_DIR/kyverno-policies/openshift-values.yaml" \
        --wait --timeout 5m
fi
echo ""

# Step 2: Apply Kueue resources
echo "--- Step 2: Applying Kueue resources ---"
kubectl apply -f "$REPO_DIR/kueue-resources/kueue-setup.yaml"
echo ""

# Step 3: Apply Kyverno policies
echo "--- Step 3: Applying Kyverno policies ---"
kubectl apply -f "$REPO_DIR/kyverno-policies/01-mutate-default-priority.yaml"
kubectl apply -f "$REPO_DIR/kyverno-policies/02-validate-priority-ceiling.yaml"
kubectl apply -f "$REPO_DIR/kyverno-policies/03-validate-gpu-type.yaml"
kubectl apply -f "$REPO_DIR/kyverno-policies/04-validate-gpu-count.yaml"
kubectl apply -f "$REPO_DIR/kyverno-policies/05-require-queue-label.yaml"
echo ""

# Step 4: Create test namespace
echo "--- Step 4: Creating test namespace ---"
kubectl apply -f "$REPO_DIR/kueue-resources/test-namespace.yaml"
echo ""

# Verify
echo "=== Verification ==="
echo ""
echo "Kyverno pods:"
kubectl get pods -n kyverno --no-headers
echo ""
echo "Cluster policies:"
kubectl get clusterpolicies --no-headers
echo ""
echo "Kueue resources:"
kubectl get resourceflavors,workloadpriorityclasses,clusterqueues --no-headers 2>/dev/null
echo ""
echo "Test namespace:"
kubectl get namespace kyverno-test --show-labels --no-headers
echo ""
echo "=== Setup complete ==="
echo ""
echo "Run the test jobs:"
echo "  kubectl apply -f kueue-resources/test-jobs.yaml"
echo ""
echo "Or test individually — see README.md for examples."
echo ""
echo "Teardown when done:"
echo "  ./scripts/teardown.sh"
