# GPUaaS Kyverno Policy Demo

Demonstrates Kyverno-based admission control for GPU scheduling on OpenShift with Kueue. These policies close the **namespace-level priority gap** in Kueue — where Kueue enforces quota at the workload level but has no mechanism to enforce per-namespace scheduling policy.

## The Problem

Kueue manages GPU quota, borrowing, and preemption, but priority is set per-job by the user. Without an additional control layer:

- Users can submit jobs at any priority, gaming preemption order
- No mechanism prevents a team from targeting GPU types they haven't been allocated
- A single job can consume an entire namespace's quota
- Jobs can bypass Kueue entirely by omitting the queue label

## The Solution

Five Kyverno ClusterPolicies that act as a mutating/validating admission webhook layer in front of Kueue:

| # | Policy | Type | Effect |
|---|--------|------|--------|
| 01 | Default priority injection | Mutate | Jobs without a priority label get the namespace's default |
| 02 | Priority ceiling | Validate | Jobs with a disallowed priority class are denied |
| 03 | GPU type restriction | Validate | Jobs targeting unallocated GPU types are denied |
| 04 | GPU count limit | Validate | Jobs requesting too many GPUs are denied |
| 05 | Queue label requirement | Validate | GPU jobs missing the Kueue queue label are denied |

## Prerequisites

- OpenShift 4.x cluster (tested on 4.20)
- Kueue operator installed (via OperatorHub)
- At least 1 GPU node (tested with 2x T4 — works with any GPU type/count)
- Helm 3
- `oc` / `kubectl` authenticated to the cluster

## Quick Start

```bash
# Deploy everything (Kyverno + Kueue resources + policies + test namespace)
./scripts/setup.sh

# Run all test jobs (3 should be denied, 2 should succeed)
kubectl apply -f kueue-resources/test-jobs.yaml

# Check what was admitted vs denied
kubectl get jobs -n kyverno-test

# Verify priority was injected on test-01-mutation
kubectl get job test-01-mutation -n kyverno-test -o jsonpath='{.metadata.labels}'

# Clean up
kubectl delete jobs --all -n kyverno-test

# Full teardown
./scripts/teardown.sh
```

## Test Cases

The test namespace `kyverno-test` is configured as a borrower with:
- Default priority: `demo-p3` (low)
- Allowed priorities: `demo-p2`, `demo-p3` (NOT `demo-p1`)
- Allowed GPU types: `Tesla-T4` only
- Max GPUs per job: `1`

| Test Job | Expected | Why |
|----------|----------|-----|
| `test-01-mutation` | ADMITTED, priority auto-injected as `demo-p3` | No priority label set, policy 01 injects default |
| `test-02-escalation` | **DENIED** | `demo-p1` not in allowed-priorities |
| `test-03-allowed` | ADMITTED | `demo-p2` is in allowed-priorities |
| `test-04-wrong-gpu` | **DENIED** | `NVIDIA-H100-80GB-HBM3` not in allowed-gpu-types |
| `test-05-too-many` | **DENIED** | 2 GPUs exceeds max-gpus-per-job of 1 |
| `test-06-no-queue` | **DENIED** | Missing `kueue.x-k8s.io/queue-name` label |

## Repository Structure

```
.
├── README.md
├── kyverno-policies/
│   ├── README.md                          # Policy details and labeling convention
│   ├── openshift-values.yaml              # Helm values for OpenShift SCC compatibility
│   ├── 01-mutate-default-priority.yaml
│   ├── 02-validate-priority-ceiling.yaml
│   ├── 03-validate-gpu-type.yaml
│   ├── 04-validate-gpu-count.yaml
│   └── 05-require-queue-label.yaml
├── kueue-resources/
│   ├── kueue-setup.yaml                   # ResourceFlavor, PriorityClasses, ClusterQueue
│   ├── test-namespace.yaml                # Test namespace with GPUaaS labels/annotations
│   └── test-jobs.yaml                     # 6 test jobs (2 pass, 4 denied)
└── scripts/
    ├── setup.sh                           # Deploy everything
    └── teardown.sh                        # Remove everything
```

## Adapting for Other Clusters

The Kueue resources use `nominalQuota: "2"` and T4 GPUs by default. To adapt:

1. **Different GPU type**: Edit `kueue-setup.yaml` ResourceFlavor `nodeLabels` and `test-namespace.yaml` allowed-gpu-types annotation
2. **More GPUs**: Edit `kueue-setup.yaml` ClusterQueue `nominalQuota` and `test-namespace.yaml` max-gpus-per-job label
3. **Different priorities**: Edit the WorkloadPriorityClasses in `kueue-setup.yaml` and update the namespace annotations/labels accordingly

## Related Projects

- [gpu-scheduling-requirements](https://github.com/AIPCC-GPUaaS/gpu-scheduling-requirements) — Full GPU scheduling test suite and demo (9 use cases, 3 GPU types, 24 GPUs)
- [monitoring-dashboard](https://github.com/AIPCC-GPUaaS/monitoring-dashboard) — Real-time GPU allocation dashboard
