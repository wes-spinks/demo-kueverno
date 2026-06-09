#!/bin/bash
# Remove GPUaaS Kyverno demo resources.
#
# Idempotent — safe to re-run. Ignores resources that don't exist.
#
# Removes: test jobs, test namespace, Kyverno policies, Kueue resources.
# Optional flags:
#   --remove-kyverno      Also uninstall Kyverno
#   --remove-appwrapper   Also uninstall AppWrapper controller
#   --remove-all          Remove everything including Kyverno and AppWrapper
#
# Usage:
#   ./scripts/teardown.sh                  # remove demo resources only
#   ./scripts/teardown.sh --remove-all     # remove everything

set -euo pipefail

REMOVE_KYVERNO=false
REMOVE_APPWRAPPER=false

for arg in "$@"; do
    case "$arg" in
        --remove-kyverno)     REMOVE_KYVERNO=true ;;
        --remove-appwrapper)  REMOVE_APPWRAPPER=true ;;
        --remove-all)         REMOVE_KYVERNO=true; REMOVE_APPWRAPPER=true ;;
    esac
done

echo "=== GPUaaS Kyverno Demo Teardown ==="
echo ""

# Step 1: Test resources
echo "--- Step 1: Test resources ---"
kubectl delete jobs --all -n kyverno-test 2>/dev/null || true
kubectl delete appwrappers --all -n kyverno-test 2>/dev/null || true
kubectl delete localqueues --all -n kyverno-test 2>/dev/null || true
kubectl delete namespace kyverno-test 2>/dev/null || true
echo "  Done."
echo ""

# Step 2: Kyverno policies
echo "--- Step 2: Kyverno policies ---"
for policy in gpuaas-mutate-default-priority gpuaas-validate-priority-ceiling \
              gpuaas-validate-gpu-type gpuaas-validate-gpu-count \
              gpuaas-require-queue-label gpuaas-deny-gpu-deployments; do
    kubectl delete clusterpolicy "$policy" 2>/dev/null || true
done
echo "  Done."
echo ""

# Step 3: Kueue resources
echo "--- Step 3: Kueue resources ---"
kubectl delete clusterqueue demo-cq 2>/dev/null || true
kubectl delete clusterqueue test-cq 2>/dev/null || true
kubectl delete workloadpriorityclass demo-p1 demo-p2 demo-p3 2>/dev/null || true
kubectl delete resourceflavor t4-gpu 2>/dev/null || true
echo "  Done."
echo ""

# Step 4: AppWrapper
if $REMOVE_APPWRAPPER; then
    echo "--- Step 4: Removing AppWrapper ---"
    kubectl delete -f https://github.com/project-codeflare/appwrapper/releases/download/v1.2.1/install.yaml 2>/dev/null || true

    # Remove from Kueue integrations
    CURRENT_FRAMEWORKS=$(kubectl get kueue cluster -o jsonpath='{.spec.config.integrations.frameworks[*]}' 2>/dev/null || echo "")
    if echo "$CURRENT_FRAMEWORKS" | grep -q "AppWrapper"; then
        kubectl patch kueue cluster --type=merge \
            -p '{"spec":{"config":{"integrations":{"frameworks":["BatchJob"]}}}}' 2>/dev/null || true
        echo "  Removed AppWrapper from Kueue integrations."
    fi
    echo "  Done."
else
    echo "--- Step 4: Skipping AppWrapper removal (pass --remove-appwrapper or --remove-all) ---"
fi
echo ""

# Step 5: Kyverno
if $REMOVE_KYVERNO; then
    echo "--- Step 5: Removing Kyverno ---"
    kubectl delete deployments --all -n kyverno --force --grace-period=0 2>/dev/null || true
    helm uninstall kyverno -n kyverno --no-hooks 2>/dev/null || true
    kubectl delete namespace kyverno --wait=false 2>/dev/null || true
    echo "  Done."
else
    echo "--- Step 5: Skipping Kyverno removal (pass --remove-kyverno or --remove-all) ---"
fi
echo ""

echo "=== Teardown complete ==="
