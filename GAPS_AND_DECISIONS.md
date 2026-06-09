# GPUaaS Admission Controller — Gaps, Decisions & Open Questions

Captures design decisions made after comparing the [job-admission-requirements.md](../job-admission-requirements.md) against the Kyverno policy prototype validated on the evals cluster (May 2026).

## Decisions Made

### D1. Priority model: inject-default + mutate-down + voluntary downgrade

**Evolution:** The initial requirements doc proposed always overwriting user-supplied priority. We initially decided to reject escalation attempts (first iteration of D1). After the PRD revision (expected-kueue-behavior-prd.md R1.1), the team agreed to **mutate down** instead of rejecting.

**Final model:**

- If the user omits priority → inject namespace default (policy 01, rule 1)
- If the user sets an allowed priority → accept it (including voluntary downgrades)
- If the user sets a priority that exceeds the ceiling → **mutate down** to namespace default, annotate original value for audit (policy 01, rule 2)
- Policy 02 remains as a safety net in case mutation is bypassed

**Rationale:** Users get a working job at the correct priority rather than an error. The audit annotation (`gpuaas.redhat.com/original-priority`) preserves traceability (R6.1). Users may still voluntarily downgrade (e.g., P3 to preserve P1 quota for critical work).

**Impact on R1.2:** Per-accelerator-type priority remains a user choice within the ceiling, not a mutation concern. The system doesn't need to know which GPU type maps to which priority — it just enforces the ceiling.

### D2. Per-accelerator-type priority: not needed at admission layer

With D1 (guardrails model), per-accelerator-type priority assignment (R1.2) is not required at the admission layer. The user selects priority within the ceiling, and Kueue handles the scheduling. If the team wants different priorities for different GPU types, they set the labels accordingly.

Kueue's ClusterQueues support multiple flavors per queue — this already works in the demo setup where each CQ has t4, a100-40gb, and h100-80gb flavors.

### D3. Accelerator bypass paths: reject for MVP, reconcile later

Kyverno policy 03 validates `nodeSelector["nvidia.com/gpu.product"]` but does not cover:
- `nodeAffinity` rules targeting GPU product labels
- `tolerations` for GPU-specific taints

**Decision:** For MVP, add a Kyverno policy that rejects workloads using node affinity or tolerations that reference GPU-related labels. Message: "Use nodeSelector for GPU type targeting." This closes the bypass without parsing complex affinity expressions.

**Future:** Extend validation to parse and validate affinity/toleration rules against the namespace's allowed GPU types, rather than blanket-rejecting them.

### D4. Multi-accelerator-type workloads: deferred

R2.3 (reject workloads requesting multiple GPU types) is deferred. Users can submit separate workloads as a workaround. Revisit when real demand for multi-type workloads emerges.

### D5. Failure mode: fail-closed as default

Fail-closed for all workloads in managed namespaces when Kyverno is unavailable. The cost of a few minutes of rejected jobs during a Kyverno outage is lower than uncontrolled GPU jobs bypassing priority and quota enforcement.

The R5.2 split (fail-open for non-GPU workloads) requires separate webhook configurations and is deferred to phase 2.

### D6. Quota changes under load: Kueue concern, not admission

R4.1–R4.3 (graceful quota reduction, no preemption on quota reduction, re-evaluate queued workloads) are runtime behaviors that belong in the Kueue domain. They should be validated as test cases in the [gpu-scheduling-requirements](https://github.com/AIPCC-GPUaaS/gpu-scheduling-requirements) test suite, not enforced by admission policies.

### D7. Workload types: Jobs only for MVP

Kueue manages several workload types (Job, JobSet, RayJob, MPIJob, AppWrapper, standalone Pod). All use the same `kueue.x-k8s.io/priority-class` label and carry GPU requests in the same pod template structure. Our Kyverno policies currently match `kind: Job` only.

**Decision:** MVP covers Jobs only. Adding other types is a one-line change per policy (add the `kind` to the `match.resources.kinds` list). The mutation and validation logic stays identical because it operates on the same labels and pod template path.

**Exception:** Standalone Pods have their resource spec at `spec.containers[0].resources` rather than `spec.template.spec.containers[0].resources`. Supporting standalone GPU pods would require a separate rule within each policy. This is low priority — most workloads go through a Job controller.

| Workload Type | Match Change Needed | Pod Template Path |
|---|---|---|
| Job | Already supported | `spec.template.spec.containers[]` |
| JobSet | Add `kind: JobSet` | `spec.replicatedJobs[].template.spec.template.spec.containers[]` (complex) |
| RayJob | Add `kind: RayJob` | Varies by Ray spec |
| MPIJob | Add `kind: MPIJob` | `spec.mpiReplicaSpecs.*.template.spec.containers[]` |
| AppWrapper | Add `kind: AppWrapper` | Wraps inner resources — would need to inspect wrapped objects |
| Pod | Separate rule | `spec.containers[]` (no `template` nesting) |

JobSet, RayJob, MPIJob, and AppWrapper have non-trivial pod template paths. Extending policies to these types may require `foreach` rules or type-specific validation rules rather than simple `kinds` additions.

### D8. Policy precedence: workload priority is the single source of truth

**Decision:** There is no precedence conflict because there is only one priority input: the workload's `kueue.x-k8s.io/priority-class` label.

The priority resolution model:

1. **User provides priority** → system validates it against the namespace ceiling (policy 02). If allowed, the workload runs at that priority. If disallowed, the workload is denied.
2. **User omits priority** → system injects the namespace default (policy 01). The namespace default is always in the allowed list, so it passes validation.

There is no per-accelerator-type priority rule at the admission layer. The user picks the priority for their workload — the system validates it's within bounds. This avoids the precedence problem entirely.

**Example:** A namespace with default P3 and ceiling P2:
- User submits A100 job at P2 → **admitted at P2** (P2 is allowed)
- User submits A100 job with no priority → **admitted at P3** (default injected)
- User submits A100 job at P1 → **denied** (P1 exceeds ceiling)
- User submits A100 job at P3 → **admitted at P3** (P3 is allowed, user voluntarily downgraded)

**Rationale:** The user knows their workload's criticality better than namespace policy can infer from GPU type. A team with P2 A100 quota might want to run a quick experiment at P3 to preserve their P2 quota for a deadline. The system should allow voluntary downgrade.

**Workload categories (R1.3):** Deferred. If needed later, categories would be a user-supplied label that selects from a namespace-defined priority mapping. The resolution model stays the same — user input → ceiling validation — with the category label as an intermediate lookup step.

### D9. GPU Deployments are denied in managed namespaces

**Source:** expected-kueue-behavior-prd.md, open question 7 (scondon).

Deployments requesting `nvidia.com/gpu` in managed namespaces are denied at admission. Kueue does not manage Deployments, so a GPU Deployment would bypass all quota, priority, and preemption controls entirely. This closes a backdoor that could be exploited accidentally or deliberately.

Implemented as Kyverno policy 06 (`06-deny-gpu-deployments.yaml`). Users needing long-running GPU workloads should use Jobs. Inference serving via AppWrapper or LeaderWorkerSet is deferred (see G8).

### D10. R1.2 formal text conflicts with agreed behavior

The PRD's R1.2 text says the system **sets** priority based on accelerator type. The inline comments from wspinks (open question 8) say user-provided priority is respected within the ceiling. These are different models.

**Decision:** The inline comments reflect the agreed behavior (D1/D8). R1.2's formal text should be updated in the PRD to match, or R1.2 should be removed from MVP scope. The guardrails model (user picks priority, system validates ceiling) handles the use case without per-accelerator-type admission rules.

## Known Gaps

### G1. Node affinity / toleration bypass (MVP workaround: D3)

A workload using `requiredDuringSchedulingIgnoredDuringExecution` node affinity to target `nvidia.com/gpu.product: NVIDIA-H100-80GB-HBM3` bypasses policy 03 entirely. The MVP workaround (reject any affinity/toleration referencing GPU labels) is a blunt instrument. Proper affinity validation is a future enhancement.

### G2. Audit: original priority value not captured

Kyverno PolicyReports log mutations and rejections, but policy 01 does not annotate the job with the original user-supplied priority before injection. Under the guardrails model (D1) this is less critical — the mutation only fires when the user omitted priority entirely, so the "original value" is always empty. But if we ever need to audit cases where users explicitly set priority (and it was accepted by policy 02), we'd need a separate audit mechanism.

### G3. Preemption event traceability (R6.3)

Kueue emits preemption events, but whether they carry enough context for the requirements (preempted workload, preempting workload, reason: owner-reclaim vs priority) has not been validated. This needs a test case.

### G4. Quota change audit (R6.4)

No mechanism exists to log ClusterQueue quota changes with before/after values and initiator identity. Would require either Kubernetes audit logging policy or a custom controller watching ClusterQueue resources.

### G5. Fail-open for non-accelerator workloads (R5.2)

Kyverno uses a single webhook with a single `failurePolicy`. Achieving fail-closed for GPU jobs and fail-open for CPU jobs simultaneously requires either separate webhook configurations or a lightweight proxy webhook. Deferred per D5.

### G6. Workload categories (R1.3)

The requirements doc mentions per-category priority within a namespace (training vs experimentation). Not needed now, but the labeling convention should accommodate it when the time comes. A `gpuaas.redhat.com/workload-category` label on jobs with a priority mapping annotation on the namespace would be the natural extension.

### G7. Borrower-vs-borrower tiebreaker

When two workloads from different borrowing namespaces have the same priority, what determines the preemption victim? Kueue uses workload-level priority — if those are equal, the tie-breaking behavior is not well-defined from a policy perspective. See [open question below](#open-borrower-vs-borrower-tiebreaker).

### G8. Inference serving workload types (Deployments deferred)

GPU Deployments are now denied (D9), but inference serving frameworks (vLLM, TGI, KServe) typically use Deployments. The team is evaluating AppWrapper and LeaderWorkerSet as Kueue-managed alternatives that provide atomic scheduling. This is deferred from MVP — the Deployment deny policy is the interim guardrail.

### G9. Preemption hooks and PVC handling

PRD open question 9 (scondon) asks about pre-suspend/pre-wakeup hooks and local storage PVC handling during preemption. This is outside Kyverno's scope — it would require Kueue-level or custom controller enhancements. If preemption can be made more graceful and flexible, it strengthens the case for Jobs over Deployments.

## Open Questions

### Overcommitment policy

Can total allocated quota (sum of all nominalQuota across ClusterQueues) exceed physical capacity? Statistical multiplexing allows promising more quota than hardware exists, relying on not all teams using their full allocation simultaneously. A hard cap is safer but wastes capacity. This is a platform operator decision, not an admission policy concern, but it affects how the approval workflow validates quota requests.

### Ownership transfer

Can ownership be transferred between namespaces? Can a namespace voluntarily relinquish ownership? The requirements doc (open question 5) raises this but no decision has been made. For now, ownership is a static admin-configured property of the ClusterQueue.

### Accelerator resource coverage

The Kyverno policies reference `nvidia.com/gpu` specifically. If AMD or Intel accelerators need to be supported, the policies need to be generalized to match any accelerator resource type. The requirements doc uses the generic term "accelerator" deliberately.

### Open: borrower-vs-borrower tiebreaker

When two workloads from different borrowing namespaces have the same workload priority AND all capacity is in use, what determines which workload gets preempted to make room for a new higher-priority submission?

Kueue's documented preemption algorithm considers (in order):
1. Whether the workload is using borrowed vs nominal quota
2. Workload priority value
3. Workload admission timestamp (FIFO — oldest admitted first is less likely to be preempted)

If priorities are equal, the third factor (timestamp) governs — the most recently admitted workload is preempted first. But this is Kueue's internal behavior, not a policy we control. The question is whether we need a **namespace-level priority** as an additional tiebreaker, or whether Kueue's timestamp-based ordering is acceptable.

See main conversation for analysis.
