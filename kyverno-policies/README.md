# Kyverno Policies for GPUaaS

Kyverno ClusterPolicies that enforce namespace-level GPU scheduling policy on top of Kueue.

Kueue manages quota, borrowing, and preemption at the **workload** level. These policies add the missing **namespace-level** enforcement: automatic priority assignment, priority escalation prevention, GPU type restrictions, and per-job GPU limits.

## Policies

| File | Type | What it does |
|------|------|-------------|
| `01-mutate-default-priority.yaml` | Mutate | Injects default Kueue priority from namespace label when a job omits it |
| `02-validate-priority-ceiling.yaml` | Validate | Denies jobs with priority classes not in the namespace's allowlist |
| `03-validate-gpu-type.yaml` | Validate | Denies jobs targeting GPU types not allocated to the namespace |
| `04-validate-gpu-count.yaml` | Validate | Denies jobs requesting more GPUs than the namespace's per-job limit |
| `05-require-queue-label.yaml` | Validate | Denies GPU jobs missing the `kueue.x-k8s.io/queue-name` label |

Kyverno processes **mutate** rules before **validate** rules, so policy 01 injects the default priority before policy 02 validates it.

## Namespace Labeling Convention

All policies key off metadata prefixed with `gpuaas.redhat.com/`. Single-value fields use **labels**, comma-separated lists use **annotations** (Kubernetes labels cannot contain commas).

### Labels

| Label | Purpose | Example |
|-------|---------|---------|
| `gpuaas.redhat.com/managed` | Activates GPUaaS policies | `"true"` |
| `gpuaas.redhat.com/default-priority` | Priority injected when a job omits one | `"demo-p2"` |
| `gpuaas.redhat.com/max-gpus-per-job` | Max GPUs any single job can request | `"4"` |
| `gpuaas.redhat.com/tier` | Quota tier (informational) | `"owner"` or `"borrower"` |

### Annotations

| Annotation | Purpose | Example |
|------------|---------|---------|
| `gpuaas.redhat.com/allowed-priorities` | Allowlist of WorkloadPriorityClass names | `"demo-p2,demo-p3"` |
| `gpuaas.redhat.com/allowed-gpu-types` | Allowlist of `nvidia.com/gpu.product` values | `"Tesla-T4"` |

## OpenShift Installation

Kyverno defaults to `runAsUser: 65534` which conflicts with OpenShift's SCC. The `openshift-values.yaml` file removes the hardcoded UID so OpenShift assigns one from the namespace's allowed range.

```bash
helm repo add kyverno https://kyverno.github.io/kyverno/
helm install kyverno kyverno/kyverno -n kyverno --create-namespace \
  -f kyverno-policies/openshift-values.yaml --wait --timeout 5m
```

## Relationship to Kueue

```
Job submitted by user
    |
    v
+----------------------+
|  Kyverno Admission   |  <- Mutates priority, validates constraints
|  (these policies)    |
+----------+-----------+
           | (admitted)
           v
+----------------------+
|  Kueue Admission     |  <- Checks quota, schedules, preempts
|  (ClusterQueue)      |
+----------+-----------+
           | (scheduled)
           v
     Job runs on GPU node
```
