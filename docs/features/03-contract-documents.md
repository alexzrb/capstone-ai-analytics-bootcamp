# Feature 03: Contract PDFs, extraction and reconciliation

## Goal
Contract PDFs with known defects are extracted with Cortex and reconciled against system data and cash flows, producing the agent input mart.

## Acceptance criteria
- [ ] 50–100 PDFs rendered from contract data: financing, leasing and an old-template layout
- [ ] Defects injected per the defect catalogue (PROJECT_SPEC 5.6); every injected defect has a ground-truth row with expected outcome
- [ ] Some PDFs are scan-like (rotated, blurred, field cut off, page missing)
- [ ] Cortex extracts: contract number, customer number, vehicle make/type, financed amount, monthly installment, customer rate, balloon/RV
- [ ] Fallback table `pdf_extractions_fallback.csv` produces the same columns when Cortex is unavailable
- [ ] Extraction signals: required fields present and well-formed; PDF installment matches annuity recalculated from its own terms
- [ ] `int_contract_reconciliation`: per contract and field, system value, extracted value, absolute and relative deviation
- [ ] `mart_doc_check_candidates` contains only validated contracts with a PDF (columns per PROJECT_SPEC 7.2)
- [ ] Rate definition (nominal vs effective) documented and applied consistently

## Plan
Render with reportlab / Jinja templates; scan effect via PyMuPDF + Pillow. PDFs to Snowflake stage; Cortex extraction into RAW table. dbt models for signals and reconciliation.

## Tasks
1. PDF templates (3 layouts)
2. Rendering script with defect injection and ground truth
3. Scan-effect step
4. Stage + Cortex extraction (and fallback load)
5. Extraction-signal model
6. Reconciliation model and agent input mart
7. Check: every ground-truth case appears correctly in the mart or quarantine

## Decisions
- PDF count kept at 50–100 (variety route needs few files).
