#!/bin/bash
# Remove GPUaaS Kyverno demo resources.
#
# Removes: test jobs, test namespace, Kyverno policies, Kueue resources.
# Optionally removes Kyverno itself (pass --remove-kyverno).
#
# Usage:
#   ./scripts/teardown.sh                  # keep Kyverno installed
#   ./scripts/teardown.sh --remove-kyverno # also uninstall Kyverno

set -euo pipefail
REMOVE_KYVERNO=false
if [[ "${1:-}" == "--remove-kyverno" ]]; then
    REMOVE_KYVERNO=true
fi

echo "=== GPUaaS Kyverno Demo Teardown ==="
echo ""

# Step 1: Delete test jobs and namespace
echo "--- Step 1: Removing test namespace ---"
kubectl delete jobs --all -n kyverno-test 2>/dev/null || true
kubectl delete localqueues --all -n kyverno-test 2>/dev/null || true
kubectl delete namespace kyverno-test 2>/dev/null || true
echo "  Done."
echo ""

# Step 2: Delete Kyverno policies
echo "--- Step 2: Removing Kyverno policies ---"
kubectl delete clusterpolicy gpuaas-mutate-default-priority 2>/dev/null || true
kubectl delete clusterpolicy gpuaas-validate-priority-ceiling 2>/dev/null || true
kubectl delete clusterpolicy gpuaas-validate-gpu-type 2>/dev/null || true
kubectl delete clusterpolicy gpuaas-validate-gpu-count 2>/dev/null || true
kubectl delete clusterpolicy gpuaas-require-queue-label 2>/dev/null || true
echo "  Done."
echo ""

# Step 3: Delete Kueue resources
echo "--- Step 3: Removing Kueue resources ---"
kubectl delete clusterqueue demo-cq 2>/dev/null || true
kubectl delete workloadpriorityclass demo-p1 demo-p2 demo-p3 2>/dev/null || true
kubectl delete resourceflavor t4-gpu 2>/dev/null || true
echo "  Done."
echo ""

# Step 4: Optionally remove Kyverno
if $REMOVE_KYVERNO; then
    echo "--- Step 4: Uninstalling Kyverno ---"
    kubectl delete deployments --all -n kyverno --force --grace-period=0 2>/dev/null || true
    helm uninstall kyverno -n kyverno --no-hooks 2>/dev/null || true
    kubectl delete namespace kyverno 2>/dev/null || true
    echo "  Done."
else
    echo "--- Step 4: Skipping Kyverno removal (pass --remove-kyverno to remove) ---"
fi

echo ""
echo "=== Teardown complete ==="
