# Feature 03: Contract PDFs, extraction and reconciliation

## Goal
Contract PDFs with known defects are extracted with Cortex and reconciled against system data and cash flows, producing the agent input mart.

## Acceptance criteria
- [x] 50–100 PDFs rendered from contract data: financing, leasing and an old-template layout (default 60; `generator/make_contract_pdfs.py`)
- [x] Defects injected per the defect catalogue (PROJECT_SPEC 5.6); every injected defect has a ground-truth row with expected outcome (`data/ground_truth/doc_check_ground_truth.csv`)
- [x] Some PDFs are scan-like (rotated, blurred, field cut off, page missing)
- [x] Cortex extracts: contract number, customer number, vehicle make/type, financed amount, monthly installment, customer rate, balloon/RV (first run: every readable field correct; see decisions)
- [ ] Fallback table `pdf_extractions_fallback.csv` produces the same columns when Cortex is unavailable (file generated; loading it is task 4)
- [x] Extraction signals: required fields present and well-formed; PDF installment matches annuity recalculated from its own terms (`int_pdf_extraction_signals`)
- [x] `int_contract_reconciliation`: per contract and field, system value, extracted value, absolute and relative deviation
- [x] `mart_doc_check_candidates` contains only validated contracts with a PDF (columns per PROJECT_SPEC 7.2)
- [ ] Rate definition (nominal vs effective) documented and applied consistently

## Plan
Render with reportlab; scan effect via pypdfium2 + Pillow (image-only PDF, rotated, blurred, noisy). PDFs to Snowflake stage; Cortex extraction into RAW table. dbt models for signals and reconciliation.

## Tasks
1. [x] PDF templates (3 layouts)
2. [x] Rendering script with defect injection and ground truth
3. [x] Scan-effect step (tested on synthetic sample data; first run on the real source pending)
4. [x] Stage + Cortex extraction (`snowflake/04_extract_documents.sql`; fallback load not needed so far)
5. [x] Extraction-signal model
6. [x] Reconciliation model and agent input mart
7. [x] Check: every ground-truth case appears correctly in the mart or quarantine (`assert_doc_check_cases_detected`: 60 of 60)

## Decisions
- PDF count kept at 50–100 (variety route needs few files).
- 2026-12-31: 60 documents by default, mix in `MIX` at the top of the generator: about half clean (incl. light scans that stay readable), the rest one defect each.
- 2026-12-31: "Keyed in wrong in the system" is simulated on the document side: the source stays untouched, the document shows a different value and stays consistent in itself (its instalment follows from its own terms). The ground truth says which side is wrong.
- 2026-12-31: Restructuring cases use restructured contracts; the document shows the original instalment (annuity of its own terms).
- 2026-12-31: Only contracts that pass all DQ rules get a document (validated data only).
- 2026-12-31: Names, addresses, lessor, brand names and VINs on the documents are made up; contract, customer and dealer numbers and amounts come from the source.
- 2026-12-31: pypdfium2 instead of PyMuPDF for the scan effect (installs as a plain wheel on Windows).
- 2026-12-31: 30 % loan documents (`LOAN_SHARE`), although the portfolio has about 10 % financing: both layouts get every defect type (balloon stays leasing only).
- 2026-12-31: Extraction follows the bootcamp unstructured-data lab (`snowflake/04_extract_documents.sql`): AI_EXTRACT directly on each PDF for the fields (with scores as extraction confidence), AI_PARSE_DOCUMENT (LAYOUT, per page) for the document text the agent and Cortex Search read. No second extraction from the parsed text: no method comparison needed.
- 2026-12-31: First extraction run (60 PDFs): all 50 readable documents correct on every key field (incl. both templates, light scans, wrong documents). Poor scans: Cortex guesses values instead of NOT_FOUND, but scores drop to 0.12-0.32 (clean 0.92-0.98). Page missing / cut off: missing values come back NOT_FOUND; on 3 documents Cortex derived the financed amount from page 1 (price - down payment).
- 2026-12-31: Extraction signals: unreliable if a key field (contract number, financed amount, instalment, rate) is NOT_FOUND or scores below 0.8, or if the document has fewer pages than its template. Text length is not a signal (old template is shorter; poor scans have normal length).
- 2026-12-31: Mart status per document: EXTRACTION_UNRELIABLE (checked first), DEVIATION, ROUNDING_ONLY, MATCH; first run 29 / 5 / 16 / 10 as planted. JSON null from Cortex must be cast (`:error::varchar is null`).
