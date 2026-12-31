# Feature 05: Agent skill 1, document check

Specified like every other feature in this folder (goal, acceptance criteria, plan, tasks, decisions); to be written out before implementation.

Input: PROJECT_SPEC sections 9.1, 9.3–9.6 and the defect catalogue in 5.6.

Key points the spec must cover:
- Works only on `mart_doc_check_candidates` in PROD
- Root cause first, then action (DISCREPANCY_REVIEW, DOCUMENT_VERIFICATION, NO_ACTION_EXPLAINED), routing and priority
- Tools the agent may call
- Hard guardrails and the GUARDRAIL_FAILED path
- Writes to OPS.REVIEW_QUEUE and OPS.AGENT_ACTION_LOG
- Evaluation against ground truth: overall and per-defect-type accuracy, false positives, false negatives
