"""Create a test delivery with deliberate data-quality defects.

Reads the clean source CSVs, copies a few real contracts as templates, changes
one thing per case and writes a separate delivery:

    data/test/contracts_defects.csv
    data/test/cashflows_defects.csv
    dbt/seeds/dq_expected_defects.csv   (ground truth: contract -> expected rule)

The clean source files are never changed. Every value is kept as raw text, so the
output has exactly the format of the source (semicolon, decimal comma, DD.MM.YYYY).

Usage (from the repo root):
    1. Set CONTRACTS_FILE and CASHFLOWS_FILE below to your clean source files.
    2. uv run python generator/make_defect_delivery.py
    (--contracts / --cashflows on the command line override the variables.)
"""
import argparse
import csv
import random
from collections import defaultdict
from datetime import date, datetime
from pathlib import Path

# ---------------------------------------------------------------------------
# Paths to the clean source files (set these). Use forward slashes on Windows,
# e.g. "C:/Data/capstone/contracts.csv". These files are only read, never changed.
CONTRACTS_FILE = r"C:\PythonProjects\dataprep-capstone\contracts_sample.csv"
CASHFLOWS_FILE = r"C:\PythonProjects\dataprep-capstone\cashflows_sample.csv"
# ---------------------------------------------------------------------------

DELIMITER = ";"
SEED = 42

# Outputs are written relative to the repo root, wherever the script is started from.
REPO_ROOT = Path(__file__).resolve().parents[1]

# Reporting date of the test delivery (same as DBT_REPORTING_DATE); used to derive
# the expected contract status from the end date.
REPORTING_DATE = date(2024, 10, 31)

ALLOWED_CURRENCIES = {"EUR", "GBP", "USD"}
COUNTRY_CURRENCY = {  # ISO2 country -> ISO currency; contract currency must be the country's currency
    **{c: "EUR" for c in "AT BE BG CY DE EE ES FI FR GR HR IE IT LT LU LV MT NL PT SI SK".split()},
    "GB": "GBP", "US": "USD", "CH": "CHF", "HU": "HUF", "PL": "PLN", "CZ": "CZK",
    "SE": "SEK", "DK": "DKK", "NO": "NOK", "RO": "RON", "TR": "TRY",
}


def _date(raw):
    try:
        return datetime.strptime(raw.strip(), "%d.%m.%Y").date()
    except (AttributeError, ValueError):
        return None


def _num(raw):
    try:
        return float(raw.strip().replace(",", "."))
    except (AttributeError, ValueError):
        return None


# Each function returns the value a careful reviewer derives from the contract's
# OTHER fields, or None when the evidence is missing or contradictory (-> ticket).
def derive_status(c):
    end, overdue = _date(c.get("EndDate")), _num(c.get("DelinquentAmount")) or 0
    if end and end > REPORTING_DATE:
        return "0"
    if end and end <= REPORTING_DATE and overdue > 0:
        return "1"
    return None


def derive_restructuring(c):
    n = _num(c.get("NumberRestructurings"))
    return None if n is None else ("Y" if n > 0 else "N")


def derive_borrower_type(c):
    rating, score = (c.get("Rating") or "").strip(), (c.get("Scoring") or "").strip()
    card = (c.get("RModelScorecard") or "").strip().upper()
    if rating and _num(rating) != 0:
        return "CF"
    if _num(rating) == 0 and score:
        return {"PRIVATE": "RP", "SME": "RSB", "SMALL BUSINESS": "RSB"}.get(card)
    return None


def derive_currency(c):
    cur = COUNTRY_CURRENCY.get((c.get("BorrowerCountry") or "").strip().upper())
    return cur if cur in ALLOWED_CURRENCIES else None


def derive_rv_guarantee(c):
    return "N" if (c.get("FinancialProductGroup") or "").strip().upper() == "STFIN" else None


DERIVE = {"status": derive_status, "restructuring": derive_restructuring,
          "borrower_type": derive_borrower_type, "currency": derive_currency,
          "rv_guarantee": derive_rv_guarantee}

# One entry per test contract. Fields:
#   id        test contract number suffix
#   contract  changes to the contract row {column: new raw value}
#   cashflow  changes to the FIRST cash flow of the contract {column: new raw value}
#   expected  list of expected rule IDs
#   kind      decision a careful reviewer would take (ground truth for the agent eval).
#             Policy: "correction" only when exactly one right value can be derived,
#             from the bad value itself or from the contract's other fields; otherwise "ticket". New legitimate values
#             are tickets too (check adding them to the seed), never exceptions.
#   new_value the expected corrected value (corrections only)
#   derive    {rule: name in DERIVE}: the expected value is derived from the contract's
#             other fields (business definitions in stg_contracts.yml). Derived -> correction
#             with that value; evidence missing or contradictory -> ticket.
#   kind      what a reviewer would decide: correction / exception / ticket
#   note      description
CASES = [
    dict(id="0001", contract={"Status": "2"}, expected=["C01"], kind="ticket", derive={"C01": "status"}, note="Status code 2 does not exist; derived from end date vs reporting date and delinquent amount"),
    dict(id="0002", contract={"FinancialProductGroup": "LEASE"}, expected=["C02"], kind="ticket", note="Product group written out (LEASE); ambiguous between OPLEA and FILEA"),
    dict(id="0003", contract={"ContractCurrency": "CHF"}, expected=["C03"], kind="ticket", derive={"C03": "currency"}, note="Currency differs from the borrower country's currency; derived from the country"),
    dict(id="0004", contract={"ContractCurrency": "EURO"}, expected=["C03"], kind="ticket", derive={"C03": "currency"}, note="Typo in currency code; derived from the borrower country"),
    dict(id="0005", contract={"RestructuringFlag": "X"}, expected=["C04"], kind="ticket", derive={"C04": "restructuring"}, note="Unknown restructuring flag; derived from the number of restructurings"),
    dict(id="0006", contract={"TriggeringEventFlag": "4"}, expected=["C05"], kind="ticket", note="Triggering event code 4 not defined"),
    dict(id="0007", contract={"RVGuaranteeFlag": "Z"}, expected=["C06"], kind="ticket", derive={"C06": "rv_guarantee"}, note="Unknown RV guarantee flag; N for standard financing, otherwise not derivable"),
    dict(id="0008", contract={"BorrowerType": "CX"}, expected=["C07"], kind="ticket", derive={"C07": "borrower_type"}, note="Borrower type CX; derived from rating, score and scorecard"),
    dict(id="0009", contract={"Brand": "XX"}, expected=["C08"], kind="ticket", note="Unknown brand code"),
    dict(id="0010", contract={"AssetTypeSegment": "TR"}, expected=["C09"], kind="ticket", note="Invalid asset segment TR; ticket to the source system"),
    dict(id="0011", contract={"NewUsed": "D"}, expected=["C10"], kind="correction", new_value="U", note="Demo vehicle coded as D; demo vehicles count as used"),
    dict(id="0012", contract={"CMSContractNumber": ""}, no_cashflows=True, expected=["C11"], kind="ticket", note="Contract number missing"),
    dict(id="0013", contract={"SourceSystem": ""}, expected=["C11", "F01"], kind="ticket", note="Source system missing; its cash flows find no contract"),
    dict(id="0014", contract={"StartDate": "31.13.2026"}, expected=["C12"], kind="ticket", note="Impossible start date 31.13.2026; the right date cannot be derived"),
    dict(id="0015", contract={"EndDate": ""}, expected=["C12"], kind="ticket", note="End date missing"),
    dict(id="0016", contract={"ContractCurrency": "HUF", "Brand": "XX"}, expected=["C03", "C08"], kind="ticket", derive={"C03": "currency"}, note="Two findings on one contract"),
    dict(id="0017", cashflow={"CashFlowAmount": "1.234,56"}, expected=["F02"], kind="ticket", note="Amount with thousands separator; cash-flow corrections not supported yet"),
    dict(id="0018", cashflow={"CashFlowDate": ""}, expected=["F02"], kind="ticket", note="Cash-flow date missing; contract held back via cash flow"),
]


def read_csv(path: Path):
    with path.open(newline="", encoding="utf-8-sig") as f:
        reader = csv.DictReader(f, delimiter=DELIMITER)
        return reader.fieldnames, list(reader)


def write_csv(path: Path, header, rows, delimiter=DELIMITER):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=header, delimiter=delimiter)
        writer.writeheader()
        writer.writerows(rows)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--contracts", default=Path(CONTRACTS_FILE), type=Path)
    ap.add_argument("--cashflows", default=Path(CASHFLOWS_FILE), type=Path)
    ap.add_argument("--out", default=REPO_ROOT / "data" / "test", type=Path)
    ap.add_argument("--seed-file", default=REPO_ROOT / "dbt" / "seeds" / "dq_expected_defects.csv", type=Path)
    args = ap.parse_args()

    for label, path in (("contracts", args.contracts), ("cash flows", args.cashflows)):
        if not path.is_file():
            raise SystemExit(f"Source file for {label} not found: {path}\n"
                             "Set CONTRACTS_FILE / CASHFLOWS_FILE at the top of this script.")

    c_header, contracts = read_csv(args.contracts)
    f_header, cashflows = read_csv(args.cashflows)

    flows_by_key = defaultdict(list)
    for row in cashflows:
        flows_by_key[(row["CMSContractNumber"].strip(), row["SourceSystem"].strip())].append(row)

    # Templates: real contracts with a complete key and at least two cash flows.
    candidates = [
        c for c in contracts
        if c["CMSContractNumber"].strip() and c["SourceSystem"].strip()
        and len(flows_by_key[(c["CMSContractNumber"].strip(), c["SourceSystem"].strip())]) >= 2
    ]
    candidates.sort(key=lambda c: (c["SourceSystem"], c["CMSContractNumber"]))
    rng = random.Random(SEED)
    templates = rng.sample(candidates, len(CASES) + 2)

    out_contracts, out_flows, expected = [], [], []

    for case, tpl in zip(CASES, templates):
        test_id = f"TEST-{case['id']}"
        src = tpl["SourceSystem"].strip()
        contract = dict(tpl, CMSContractNumber=test_id)
        contract.update(case.get("contract", {}))
        out_contracts.append(contract)

        if not case.get("no_cashflows"):
            flows = [dict(f, CMSContractNumber=test_id)
                     for f in flows_by_key[(tpl["CMSContractNumber"].strip(), src)]]
            flows[0].update(case.get("cashflow", {}))
            out_flows.extend(flows)

        # Ground truth: the keys as the pipeline will see them.
        exp_contract_id = contract["CMSContractNumber"].strip()
        exp_source = contract["SourceSystem"].strip()
        for rule in case["expected"]:
            if rule == "F01":
                # cash flows keep the template's source system; the contract has none
                exp_source_rule = src
            else:
                exp_source_rule = exp_source
            kind, new_value = case["kind"], case.get("new_value", "")
            how = case.get("derive", {}).get(rule)
            if how:
                derived = DERIVE[how](contract)
                kind, new_value = ("correction", derived) if derived else ("ticket", "")
            expected.append(dict(
                test_case=test_id, rule_id=rule, contract_id=exp_contract_id,
                source_system=exp_source_rule, expected_decision=kind,
                expected_new_value=new_value, note=case["note"],
            ))

    # C15: a real contract delivered a second time (duplicate key).
    dup = dict(templates[len(CASES)])
    out_contracts.append(dup)
    expected.append(dict(
        test_case="DUP-0001", rule_id="C15", contract_id=dup["CMSContractNumber"].strip(),
        source_system=dup["SourceSystem"].strip(), expected_decision="ticket", expected_new_value="",
        note="Contract delivered twice",
    ))

    # F01: cash flows for a contract that does not exist.
    orphan_tpl = templates[len(CASES) + 1]
    orphan_src = orphan_tpl["SourceSystem"].strip()
    orphan_flows = [dict(f, CMSContractNumber="TEST-0099")
                    for f in flows_by_key[(orphan_tpl["CMSContractNumber"].strip(), orphan_src)]]
    out_flows.extend(orphan_flows)
    expected.append(dict(
        test_case="TEST-0099", rule_id="F01", contract_id="TEST-0099", source_system=orphan_src,
        expected_decision="ticket", expected_new_value="", note="Cash flows without a contract",
    ))

    write_csv(args.out / "contracts_defects.csv", c_header, out_contracts)
    write_csv(args.out / "cashflows_defects.csv", f_header, out_flows)
    write_csv(args.seed_file,
              ["test_case", "rule_id", "contract_id", "source_system", "expected_decision",
               "expected_new_value", "note"],
              expected, delimiter=",")  # dbt seeds are comma-separated

    print(f"contracts: {len(out_contracts)} rows -> {args.out / 'contracts_defects.csv'}")
    print(f"cash flows: {len(out_flows)} rows -> {args.out / 'cashflows_defects.csv'}")
    print(f"expected defects: {len(expected)} rows -> {args.seed_file}")


if __name__ == "__main__":
    main()
