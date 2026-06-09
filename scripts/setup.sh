#!/bin/bash
# Deploy the full GPUaaS Kyverno demo stack.
#
# Idempotent — safe to re-run. Each step checks current state before acting.
#
# Installs/configures:
#   1. Kyverno (admission controller)
#   2. AppWrapper controller (Deployment-under-Kueue support)
#   3. Kueue integrations (adds AppWrapper framework)
#   4. Kueue resources (ResourceFlavor, PriorityClasses, ClusterQueue)
#   5. Kyverno policies (6 ClusterPolicies)
#   6. Test namespace with GPUaaS labels
#
# Prerequisites:
#   - oc/kubectl authenticated to an OpenShift cluster with Kueue operator
#   - Helm 3
#
# Usage:
#   ./scripts/setup.sh

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"

echo "=== GPUaaS Kyverno Demo Setup ==="
echo ""

# --- Preflight checks ---
if ! kubectl get nodes &>/dev/null; then
    echo "ERROR: Not connected to a Kubernetes cluster."
    echo "Run: oc login --token=... --server=..."
    exit 1
fi

if ! helm version --short &>/dev/null; then
    echo "ERROR: Helm not found. Install Helm 3."
    exit 1
fi

# Verify Kueue operator is installed
if ! kubectl get crd kueues.kueue.openshift.io &>/dev/null; then
    echo "ERROR: Red Hat Build of Kueue operator not found."
    echo "Install it via OperatorHub first."
    exit 1
fi

echo "Cluster: $(kubectl cluster-info 2>&1 | head -1)"
echo ""

# --- Step 1: Kyverno ---
echo "--- Step 1: Kyverno ---"
if kubectl get pods -n kyverno -l app.kubernetes.io/component=admission-controller --no-headers 2>/dev/null | grep -q Running; then
    echo "  Already running. Skipping."
else
    echo "  Installing Kyverno v1.18.0..."
    helm repo add kyverno https://kyverno.github.io/kyverno/ 2>/dev/null || true
    helm repo update kyverno >/dev/null 2>&1

    if helm status kyverno -n kyverno &>/dev/null; then
        echo "  Helm release exists but pods unhealthy. Upgrading..."
        helm upgrade kyverno kyverno/kyverno -n kyverno \
            -f "$REPO_DIR/kyverno-policies/openshift-values.yaml" \
            --wait --timeout 5m
    else
        # Clean up any leftover namespace from a failed install
        kubectl delete namespace kyverno --wait=false 2>/dev/null || true
        sleep 3
        helm install kyverno kyverno/kyverno -n kyverno --create-namespace \
            -f "$REPO_DIR/kyverno-policies/openshift-values.yaml" \
            --wait --timeout 5m
    fi
    echo "  Installed."
fi
echo ""

# --- Step 2: AppWrapper controller ---
echo "--- Step 2: AppWrapper controller ---"
if kubectl get crd appwrappers.workload.codeflare.dev &>/dev/null; then
    echo "  CRD already exists. Checking controller..."
    if kubectl get pods -n appwrapper-system --no-headers 2>/dev/null | grep -q Running; then
        echo "  Controller running. Skipping."
    else
        echo "  CRD exists but controller not running. Re-applying..."
        kubectl apply --server-side -f https://github.com/project-codeflare/appwrapper/releases/download/v1.2.1/install.yaml
        kubectl rollout status deployment/appwrapper-controller-manager -n appwrapper-system --timeout=120s
        echo "  Controller started."
    fi
else
    echo "  Installing AppWrapper v1.2.1..."
    kubectl apply --server-side -f https://github.com/project-codeflare/appwrapper/releases/download/v1.2.1/install.yaml
    kubectl rollout status deployment/appwrapper-controller-manager -n appwrapper-system --timeout=120s
    echo "  Installed."
fi
echo ""

# --- Step 3: Kueue integrations ---
echo "--- Step 3: Kueue integrations ---"
CURRENT_FRAMEWORKS=$(kubectl get kueue cluster -o jsonpath='{.spec.config.integrations.frameworks[*]}' 2>/dev/null || echo "")
if echo "$CURRENT_FRAMEWORKS" | grep -q "AppWrapper"; then
    echo "  AppWrapper already in Kueue integrations. Skipping."
else
    echo "  Adding AppWrapper to Kueue integrations..."
    kubectl patch kueue cluster --type=merge \
        -p '{"spec":{"config":{"integrations":{"frameworks":["BatchJob","AppWrapper"]}}}}' 2>&1
    echo "  Waiting for Kueue controller to reconcile..."
    sleep 15
    # Verify
    if kubectl get configmap kueue-manager-config -n openshift-kueue-operator \
        -o jsonpath='{.data.controller_manager_config\.yaml}' 2>/dev/null | grep -q "appwrapper"; then
        echo "  Kueue integrations updated."
    else
        echo "  WARNING: Kueue configmap may not have reconciled yet. Check manually."
    fi
fi
echo ""

# --- Step 4: Kueue resources ---
echo "--- Step 4: Kueue resources ---"
kubectl apply -f "$REPO_DIR/kueue-resources/kueue-setup.yaml" 2>&1 | sed 's/^/  /'
echo ""

# --- Step 5: Kyverno policies ---
echo "--- Step 5: Kyverno policies ---"
for policy in "$REPO_DIR"/kyverno-policies/0*.yaml; do
    kubectl apply -f "$policy" 2>&1 | sed 's/^/  /'
done
echo ""

# --- Step 6: Test namespace ---
echo "--- Step 6: Test namespace ---"
kubectl apply -f "$REPO_DIR/kueue-resources/test-namespace.yaml" 2>&1 | sed 's/^/  /'
echo ""

# --- Verification ---
echo "=== Verification ==="
echo ""
echo "Kyverno:"
kubectl get pods -n kyverno --no-headers 2>&1 | sed 's/^/  /'
echo ""
echo "AppWrapper:"
kubectl get pods -n appwrapper-system --no-headers 2>&1 | sed 's/^/  /'
echo ""
echo "Kueue integrations:"
kubectl get kueue cluster -o jsonpath='  {.spec.config.integrations.frameworks[*]}' 2>&1
echo ""
echo ""
echo "Cluster policies:"
kubectl get clusterpolicies --no-headers 2>&1 | sed 's/^/  /'
echo ""
echo "Kueue resources:"
kubectl get resourceflavors,workloadpriorityclasses,clusterqueues --no-headers 2>&1 | sed 's/^/  /'
echo ""
echo "Test namespace:"
kubectl get namespace kyverno-test --no-headers 2>&1 | sed 's/^/  /'
echo ""
echo "=== Setup complete ==="
echo ""
echo "Run tests:     kubectl apply -f kueue-resources/test-jobs.yaml"
echo "Teardown:      ./scripts/teardown.sh"
