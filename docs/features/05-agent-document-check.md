# Feature 05: Agent skill 1, document check

This feature is specified with **Spec Kit**. The spec, plan and tasks live under `specs/` (created by `/speckit-specify`, `/speckit-plan`, `/speckit-tasks`).

Input for `/speckit-specify`: PROJECT_SPEC sections 9.1, 9.3–9.6 and the defect catalogue in 5.6.

Key points the spec must cover:
- Works only on `mart_doc_check_candidates` in PROD
- Root cause first, then action (DISCREPANCY_REVIEW, DOCUMENT_VERIFICATION, NO_ACTION_EXPLAINED), routing and priority
- Tools the agent may call
- Hard guardrails and the GUARDRAIL_FAILED path
- Writes to OPS.REVIEW_QUEUE and OPS.AGENT_ACTION_LOG
- Evaluation against ground truth: overall and per-defect-type accuracy, false positives, false negatives
