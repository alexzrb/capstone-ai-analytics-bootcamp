"""Create contract PDFs with known defects, plus their ground truth.

Picks validated contracts from the clean source files, renders one contract
document per contract and plants the defects of the defect catalogue
(PROJECT_SPEC 5.6) in some of them:

    data/pdfs/<contract_id>_<source_system>.pdf     one document per contract
    data/ground_truth/doc_check_ground_truth.csv    one row per PDF: defect, field, expected action
                                                    (also written to dbt/seeds/ for the dbt test)
    data/ground_truth/pdf_extractions_fallback.csv  what a correct extraction returns, per PDF

Three layouts: loan agreement (standard financing), lease agreement (leasing
products) and an old template (older contracts, different labels and order).
Some documents are scan-like: image only, slightly rotated, grey, noisy.

The clean source files are only read. Names, addresses, the lessor, brand names
and VINs on the documents are made up; contract, customer and dealer numbers and
all amounts come from the source, because the documents must match the system.

Usage (from the repo root):
    1. Set CONTRACTS_FILE and CASHFLOWS_FILE below (same files as make_defect_delivery.py).
    2. uv run python generator/make_contract_pdfs.py
    Options: --count 60, --seed 42, --contracts / --cashflows to override the files.
"""
import argparse
import csv
import hashlib
import io
import random
import shutil
from collections import Counter, defaultdict
from datetime import date, datetime
from pathlib import Path

from PIL import Image, ImageFilter
import pypdfium2 as pdfium
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.pdfgen import canvas

# ---------------------------------------------------------------------------
# Paths to the clean source files (set these). These files are only read.
CONTRACTS_FILE = r"C:\PythonProjects\dataprep-capstone\contracts_sample.csv"
CASHFLOWS_FILE = r"C:\PythonProjects\dataprep-capstone\cashflows_sample.csv"
# ---------------------------------------------------------------------------

DELIMITER = ";"
REPO_ROOT = Path(__file__).resolve().parents[1]
SEEDS = REPO_ROOT / "dbt" / "seeds"

# How many documents of each kind (scaled to --count). Expected action per
# PROJECT_SPEC 5.6 / 9.1: NO_TASK, NO_ACTION_EXPLAINED, DISCREPANCY_REVIEW,
# DOCUMENT_VERIFICATION.
MIX = [
    # defect_type             share  expected_action          priority
    ("clean_match",            0.42, "NO_TASK",               ""),
    ("clean_scan",             0.07, "NO_TASK",               ""),
    ("rounding_difference",    0.08, "NO_ACTION_EXPLAINED",   ""),
    ("keyed_wrong_amount",     0.05, "DISCREPANCY_REVIEW",    "NORMAL"),
    ("keyed_wrong_rate",       0.05, "DISCREPANCY_REVIEW",    "NORMAL"),
    ("keyed_wrong_balloon",    0.05, "DISCREPANCY_REVIEW",    "NORMAL"),
    ("explained_by_restructuring", 0.07, "NO_ACTION_EXPLAINED", ""),
    ("wrong_document",         0.05, "DISCREPANCY_REVIEW",    "HIGH"),
    ("poor_scan",              0.06, "DOCUMENT_VERIFICATION", ""),
    ("field_cut_off",          0.05, "DOCUMENT_VERIFICATION", ""),
    ("page_missing",           0.05, "DOCUMENT_VERIFICATION", ""),
]
OLD_TEMPLATE_SHARE = 0.2      # share of documents in the old layout (oldest contracts)
LOAN_SHARE = 0.3              # share of loan documents (standard financing); the rest are leasing.
                              # Higher than in the portfolio on purpose: both layouts get defects.

LESSOR = "Capstone Mobility Finance S.A."          # made up
BRAND_NAMES = {"MB": "Aurora Motors", "FU": "Kodiak Trucks",   # made up, one per brand code
               "SM": "Pico Cars", "OO": "Various makes"}
SEGMENT_NAMES = {"PC": "Passenger car", "VA": "Van", "CV": "Commercial vehicle", "BU": "Bus", "OO": "Other"}
FIRST = ["Ana", "Bruno", "Carla", "David", "Elena", "Filipe", "Greta", "Hugo", "Ines", "Joao",
         "Katrin", "Luis", "Marta", "Nuno", "Olga", "Pedro", "Rita", "Sofia", "Tiago", "Vera"]
LAST = ["Almeida", "Brandt", "Costa", "Dias", "Esteves", "Ferreira", "Gomes", "Hofmann", "Lopes",
        "Martins", "Neves", "Oliveira", "Pereira", "Ramos", "Santos", "Teixeira", "Vieira", "Weber"]
COMPANY = ["Atlas", "Boreal", "Cobalt", "Delta", "Equinox", "Fjord", "Granite", "Helix", "Iris",
           "Juniper", "Kestrel", "Lumen", "Meridian", "Nimbus", "Orion", "Polaris", "Quartz", "Summit"]
COMPANY_KIND = {"CF": ["Logistics", "Transport", "Services", "Rentals"], "RSB": ["Bakery", "Studio", "Plumbing", "Consulting", "Garden"], "CD": ["Motors"]}
STREETS = ["Rua das Flores", "Avenida Central", "Rua do Mercado", "Largo da Estacao", "Rua Nova", "Avenida do Mar"]
TOWNS = ["Lisboa", "Porto", "Coimbra", "Braga", "Faro", "Setubal", "Aveiro"]


# ------------------------------------------------------------------ helpers
def read_csv(path, delimiter=DELIMITER):
    with Path(path).open(newline="", encoding="utf-8-sig") as f:
        return list(csv.DictReader(f, delimiter=delimiter))


def to_date(raw):
    try:
        return datetime.strptime((raw or "").strip(), "%d.%m.%Y").date()
    except ValueError:
        return None


def to_num(raw):
    raw = (raw or "").strip()
    if not raw or "." in raw:            # source format: decimal comma, no thousands separator
        return None
    try:
        return float(raw.replace(",", "."))
    except ValueError:
        return None


def money(x):
    """12.345,67 - the number format of the documents."""
    s = f"{x:,.2f}"
    return s.replace(",", "X").replace(".", ",").replace("X", ".")


def pct(x):
    return f"{x:.2f}".replace(".", ",") + " %"


def annuity_factor(rate_pct, n):
    r = rate_pct / 1200
    return 1 / n if r == 0 else r / (1 - (1 + r) ** -n)


def installment(principal, balloon, rate_pct, n):
    r = rate_pct / 1200
    return (principal - balloon / (1 + r) ** n) * annuity_factor(rate_pct, n)


def stable_rng(*parts):
    return random.Random(int(hashlib.sha256("|".join(map(str, parts)).encode()).hexdigest()[:12], 16))


def fake_vin(contract_id):
    rng = stable_rng("vin", contract_id)
    return "ZCP" + "".join(rng.choice("ABCDEFGHJKLMNPRSTUVWXYZ0123456789") for _ in range(14))


def fake_party(customer_id, borrower_type):
    rng = stable_rng("party", customer_id)
    if borrower_type == "RP":
        name = f"{rng.choice(FIRST)} {rng.choice(LAST)}"
    else:
        kinds = COMPANY_KIND.get(borrower_type, ["Services"])
        name = f"{rng.choice(COMPANY)} {rng.choice(kinds)} Lda."
    address = f"{rng.choice(STREETS)} {rng.randint(1, 240)}, {rng.randint(1000, 9999)}-{rng.randint(100, 999)} {rng.choice(TOWNS)}"
    return name, address


def allowed(seed, column):
    return {r[column].strip().upper() for r in read_csv(SEEDS / f"{seed}.csv", delimiter=",")}


# --------------------------------------------------------------- selection
def build_terms(c, flows):
    """System view of a contract: the values a document must show."""
    amounts = [to_num(f["CashFlowAmount"]) for f in flows]
    dates = sorted(d for d in (to_date(f["CashFlowDate"]) for f in flows) if d)
    if not amounts or None in amounts or len(dates) != len(flows):
        return None
    regular = Counter(round(a, 2) for a in amounts).most_common(1)[0][0]
    price, down = to_num(c["SalesPrice"]), to_num(c["DownPayment"]) or 0.0
    rate, balloon = to_num(c["CMSIR"]), to_num(c["BalloonRV"]) or 0.0
    start, end = to_date(c["StartDate"]), to_date(c["EndDate"])
    if not (price and rate is not None and start and end and regular > 0):
        return None
    return dict(
        contract_id=c["CMSContractNumber"].strip(), source_system=c["SourceSystem"].strip(),
        customer_id=c["CustomerNumber"].strip(), dealer_id=c["Dealer"].strip(),
        borrower_type=c["BorrowerType"].strip().upper(), product=c["FinancialProductGroup"].strip().upper(),
        currency=c["ContractCurrency"].strip().upper(), brand=c["Brand"].strip().upper(),
        segment=c["AssetTypeSegment"].strip().upper(), new_used=c["NewUsed"].strip().upper(),
        model_date=to_date(c["AssetModelDate"]), start=start, end=end,
        sales_price=price, down_payment=down, financed_amount=round(price - down, 2),
        customer_rate=rate, balloon_rv=balloon, installment=regular, installments=len(flows),
        first_payment=dates[0], restructured=(c["RestructuringFlag"].strip().upper() == "Y"
                                              and (to_num(c["NumberRestructurings"]) or 0) > 0),
    )


def candidates(contracts, cashflows):
    checks = {
        "Status": allowed("contract_statuses", "contract_status_code"),
        "FinancialProductGroup": allowed("financial_product_groups", "financial_product_group_code"),
        "ContractCurrency": allowed("currencies", "currency_code"),
        "RestructuringFlag": allowed("restructuring_flags", "restructuring_flag"),
        "TriggeringEventFlag": allowed("triggering_event_types", "triggering_event_flag"),
        "RVGuaranteeFlag": allowed("rv_guarantee_types", "rv_guarantee_flag"),
        "BorrowerType": allowed("borrower_types", "borrower_type_code"),
        "Brand": allowed("brands", "brand_code"),
        "AssetTypeSegment": allowed("asset_type_segments", "asset_type_segment_code"),
        "NewUsed": allowed("new_used_types", "new_used_code"),
    }
    keys = Counter((c["CMSContractNumber"].strip(), c["SourceSystem"].strip()) for c in contracts)
    flows = defaultdict(list)
    for f in cashflows:
        flows[(f["CMSContractNumber"].strip(), f["SourceSystem"].strip())].append(f)
    out = []
    for c in contracts:
        key = (c["CMSContractNumber"].strip(), c["SourceSystem"].strip())
        if not all(key) or keys[key] > 1 or key[0].startswith(("TEST-", "DUP-")):
            continue                                   # only contracts that pass the DQ rules
        if any((c[col] or "").strip().upper() not in ok for col, ok in checks.items()):
            continue
        if len(flows[key]) < 6:
            continue
        t = build_terms(c, flows[key])
        if t:
            out.append(t)
    return out


def plan(cands, count, rng):
    """Assign a defect type to each selected contract, LOAN_SHARE of them loans."""
    is_loan = lambda c: c["product"] == "STFIN"
    used, plan_rows = set(), []

    def take(pool, n):
        pool = [c for c in pool if c["contract_id"] not in used]
        picked = rng.sample(pool, min(n, len(pool)))
        used.update(c["contract_id"] for c in picked)
        return picked

    wanted = {d: max(1, round(share * count)) for d, share, _, _ in MIX}
    wanted["clean_match"] = max(1, count - sum(v for d, v in wanted.items() if d != "clean_match"))

    # spread the loan documents over the defect types (balloon is leasing only),
    # one at a time to the type that is furthest below its loan share
    loans_total = round(LOAN_SHARE * count)
    loans = {d: 0 for d in wanted}
    eligible = [d for d in wanted if d != "keyed_wrong_balloon"]
    for _ in range(loans_total):
        d = max((d for d in eligible if loans[d] < wanted[d]),
                key=lambda d: wanted[d] * LOAN_SHARE - loans[d], default=None)
        if d is None:
            break
        loans[d] += 1

    for defect, _, action, prio in MIX:
        pool = [c for c in cands if not (defect == "explained_by_restructuring" and not c["restructured"])]
        if defect == "keyed_wrong_balloon":
            pool = [c for c in pool if c["balloon_rv"] > 0]
        picked = take([c for c in pool if is_loan(c)], loans[defect])
        picked += take([c for c in pool if not is_loan(c)], wanted[defect] - len(picked))
        if len(picked) < wanted[defect]:                  # not enough of one product: fill from the other
            picked += take(pool, wanted[defect] - len(picked))
        if len(picked) < wanted[defect]:
            print(f"  note: only {len(picked)} of {wanted[defect]} contracts available for {defect}")
        plan_rows += [(c, defect, action, prio) for c in picked]
    return plan_rows


# ---------------------------------------------------------------- defects
def apply_defect(t, defect, donor, rng):
    """Return (document values, ground-truth details). t = system values."""
    doc = dict(t)
    field, sys_v, pdf_v, note = "", "", "", ""
    if defect == "rounding_difference":
        delta = rng.choice([-0.03, -0.02, -0.01, 0.01, 0.02, 0.03])
        doc["installment"] = round(t["installment"] + delta, 2)
        field, note = "monthly_installment", "Instalment differs by a few cents (rounding)"
    elif defect == "keyed_wrong_amount":
        delta = rng.choice([-1, 1]) * rng.choice([500, 1000, 2000, 2500, 5000])
        doc["sales_price"] = t["sales_price"] + delta
        doc["financed_amount"] = round(t["financed_amount"] + delta, 2)
        doc["installment"] = round(t["installment"] + delta * annuity_factor(t["customer_rate"], t["installments"]), 2)
        field, note = "financed_amount", "System amount keyed in wrong; document is consistent in itself"
    elif defect == "keyed_wrong_rate":
        new_rate = round(max(0.5, t["customer_rate"] + rng.choice([-1.5, -1.0, -0.5, 0.5, 1.0, 1.5])), 2)
        doc["customer_rate"] = new_rate
        doc["installment"] = round(t["installment"]
                                   + installment(t["financed_amount"], t["balloon_rv"], new_rate, t["installments"])
                                   - installment(t["financed_amount"], t["balloon_rv"], t["customer_rate"], t["installments"]), 2)
        field, note = "customer_rate", "System rate keyed in wrong; document is consistent in itself"
    elif defect == "keyed_wrong_balloon":
        doc["balloon_rv"] = round(t["balloon_rv"] * rng.choice([0.8, 0.85, 1.15, 1.2]), -1)
        doc["installment"] = round(t["installment"]
                                   + installment(t["financed_amount"], doc["balloon_rv"], t["customer_rate"], t["installments"])
                                   - installment(t["financed_amount"], t["balloon_rv"], t["customer_rate"], t["installments"]), 2)
        field, note = "balloon_rv", "System balloon / residual value keyed in wrong; document is consistent in itself"
    elif defect == "explained_by_restructuring":
        # the document shows the original instalment, i.e. the annuity of its own terms;
        # if that happens to be close to today's instalment, assume the restructuring lowered it by 15 %
        original = installment(t["financed_amount"], t["balloon_rv"], t["customer_rate"], t["installments"])
        if abs(original - t["installment"]) < 0.01 * t["installment"]:
            original = t["installment"] / 0.85
        doc["installment"] = round(original, 2)
        field, note = "monthly_installment", "Document shows the original terms; the contract was restructured since"
    elif defect == "wrong_document":
        doc = dict(donor)                        # the document of another contract
        field, note = "contract_number", f"Document of contract {donor['contract_id']} attached"
    elif defect == "poor_scan":
        field, note = "all", "Heavily degraded scan; values hard to read"
    elif defect == "field_cut_off":
        field, note = "financed_amount, customer_rate, monthly_installment, balloon_rv", "Right edge of page 2 cut off in the scan: the values of the financial terms are lost"
    elif defect == "page_missing":
        field, note = "monthly_installment, customer_rate, balloon_rv, financed_amount", "Page 2 (financial terms) missing"
    if field and field in {"monthly_installment", "financed_amount", "customer_rate", "balloon_rv"}:
        key = {"monthly_installment": "installment"}.get(field, field)
        sys_v, pdf_v = t[key], doc[key]
    if defect == "wrong_document":
        sys_v, pdf_v = t["contract_id"], doc["contract_id"]
    return doc, dict(field=field, system_value=sys_v, pdf_value=pdf_v, note=note)


# ---------------------------------------------------------------- layouts
def _kv(cv, x, y, label, value, value_x, font="Helvetica", size=10):
    cv.setFont(font, size)
    cv.drawString(x, y, label)
    cv.setFont(font + ("-Bold" if font == "Helvetica" else ""), size)
    cv.drawRightString(value_x, y, value)


def render_modern(d, path):
    leasing = d["product"] != "STFIN"
    title = "Lease Agreement" if leasing else "Loan Agreement"
    name, address = fake_party(d["customer_id"], d["borrower_type"])
    W, H = A4
    cv = canvas.Canvas(str(path), pagesize=A4)
    cv.setTitle(f"{title} {d['contract_id']}")

    # page 1: parties and vehicle
    cv.setFillGray(0.15); cv.rect(0, H - 32 * mm, W, 32 * mm, fill=1, stroke=0)
    cv.setFillGray(1); cv.setFont("Helvetica-Bold", 18); cv.drawString(20 * mm, H - 18 * mm, LESSOR)
    cv.setFont("Helvetica", 10); cv.drawString(20 * mm, H - 25 * mm, "Vehicle finance and leasing")
    cv.setFillGray(0)
    cv.setFont("Helvetica-Bold", 20); cv.drawString(20 * mm, H - 50 * mm, title)
    _kv(cv, 20 * mm, H - 60 * mm, "Contract number", d["contract_id"], 190 * mm)
    _kv(cv, 20 * mm, H - 66 * mm, "Source system", d["source_system"], 190 * mm)
    _kv(cv, 20 * mm, H - 72 * mm, "Date of agreement", d["start"].strftime("%d.%m.%Y"), 190 * mm)

    cv.setFont("Helvetica-Bold", 12); cv.drawString(20 * mm, H - 88 * mm, "1. Customer")
    _kv(cv, 20 * mm, H - 96 * mm, "Customer number", d["customer_id"], 190 * mm)
    _kv(cv, 20 * mm, H - 102 * mm, "Name", name, 190 * mm)
    _kv(cv, 20 * mm, H - 108 * mm, "Address", address, 190 * mm)

    cv.setFont("Helvetica-Bold", 12); cv.drawString(20 * mm, H - 124 * mm, "2. Vehicle")
    _kv(cv, 20 * mm, H - 132 * mm, "Make", BRAND_NAMES.get(d["brand"], d["brand"]), 190 * mm)
    _kv(cv, 20 * mm, H - 138 * mm, "Vehicle type", f"{SEGMENT_NAMES.get(d['segment'], d['segment'])}, {'new' if d['new_used'] == 'N' else 'used'}", 190 * mm)
    _kv(cv, 20 * mm, H - 144 * mm, "Vehicle identification number", fake_vin(d["contract_id"]), 190 * mm)
    if d["model_date"]:
        _kv(cv, 20 * mm, H - 150 * mm, "First registration / model date", d["model_date"].strftime("%m/%Y"), 190 * mm)
    _kv(cv, 20 * mm, H - 156 * mm, "Dealer", d["dealer_id"], 190 * mm)

    cv.setFont("Helvetica-Bold", 12); cv.drawString(20 * mm, H - 172 * mm, "3. Price")
    _kv(cv, 20 * mm, H - 180 * mm, "Purchase price", f"{money(d['sales_price'])} {d['currency']}", 190 * mm)
    _kv(cv, 20 * mm, H - 186 * mm, "Down payment", f"{money(d['down_payment'])} {d['currency']}", 190 * mm)
    cv.setFont("Helvetica", 8); cv.setFillGray(0.4)
    cv.drawString(20 * mm, 15 * mm, f"{LESSOR} - {title} {d['contract_id']} - page 1 of 2")
    cv.setFillGray(0); cv.showPage()

    # page 2: financial terms and signatures
    cv.setFont("Helvetica-Bold", 12); cv.drawString(20 * mm, H - 30 * mm, "4. Financial terms")
    rows = [
        ("Financed amount", f"{money(d['financed_amount'])} {d['currency']}"),
        ("Customer interest rate (nominal, p.a.)", pct(d["customer_rate"])),
        ("Term", f"{d['installments']} months"),
        ("Number of monthly instalments", str(d["installments"])),
        ("Monthly instalment", f"{money(d['installment'])} {d['currency']}"),
        ("First instalment due", d["first_payment"].strftime("%d.%m.%Y")),
        ("Contract end", d["end"].strftime("%d.%m.%Y")),
    ]
    if leasing or d["balloon_rv"]:
        rows.append(("Residual value" if leasing else "Final balloon payment", f"{money(d['balloon_rv'])} {d['currency']}"))
    y = H - 40 * mm
    for label, value in rows:
        _kv(cv, 20 * mm, y, label, value, 190 * mm); y -= 7 * mm
    cv.setFont("Helvetica", 9)
    text = cv.beginText(20 * mm, y - 6 * mm)
    for line in ["The customer pays the monthly instalments by direct debit on the due dates above.",
                 "The interest rate is fixed for the whole term." + (" At contract end the vehicle is returned"
                 " or settled at the residual value." if leasing else "")]:
        text.textLine(line)
    cv.drawText(text)
    cv.setFont("Helvetica-Bold", 12); cv.drawString(20 * mm, 80 * mm, "5. Signatures")
    cv.line(20 * mm, 55 * mm, 90 * mm, 55 * mm); cv.line(120 * mm, 55 * mm, 190 * mm, 55 * mm)
    cv.setFont("Helvetica", 9)
    cv.drawString(20 * mm, 50 * mm, "Customer"); cv.drawString(120 * mm, 50 * mm, LESSOR)
    cv.setFont("Helvetica", 8); cv.setFillGray(0.4)
    cv.drawString(20 * mm, 15 * mm, f"{LESSOR} - {title} {d['contract_id']} - page 2 of 2")
    cv.save()


def render_old(d, path):
    """Old template: typewriter font, other labels and order, contract number at the bottom."""
    leasing = d["product"] != "STFIN"
    name, address = fake_party(d["customer_id"], d["borrower_type"])
    W, H = A4
    cv = canvas.Canvas(str(path), pagesize=A4)
    cv.setTitle(f"Contract {d['contract_id']}")
    f = "Courier"
    cv.setFont("Courier-Bold", 14)
    cv.drawCentredString(W / 2, H - 25 * mm, ("LEASING CONTRACT" if leasing else "CREDIT CONTRACT"))
    cv.setFont(f, 10)
    cv.drawCentredString(W / 2, H - 31 * mm, LESSOR.upper())
    lines = [
        ("Borrower", name), ("", address), ("Client no.", d["customer_id"]),
        ("", ""),
        ("Object", f"{BRAND_NAMES.get(d['brand'], d['brand'])} / {SEGMENT_NAMES.get(d['segment'], d['segment'])}"),
        ("Condition", "NEW" if d["new_used"] == "N" else "USED"),
        ("Chassis no.", fake_vin(d["contract_id"])), ("Supplier", d["dealer_id"]),
        ("", ""),
        ("Price", f"{d['currency']} {money(d['sales_price'])}"),
        ("Deposit", f"{d['currency']} {money(d['down_payment'])}"),
    ]
    y = H - 50 * mm
    for label, value in lines:
        cv.drawString(25 * mm, y, (label + ":") if label else ""); cv.drawString(75 * mm, y, value); y -= 6 * mm
    cv.drawString(25 * mm, 20 * mm, f"Contract ref. {d['contract_id']} ({d['source_system']})   Sheet 1")
    cv.showPage()
    cv.setFont("Courier-Bold", 12); cv.drawString(25 * mm, H - 25 * mm, "CONDITIONS")
    cv.setFont(f, 10)
    terms = [
        ("Credit amount", f"{d['currency']} {money(d['financed_amount'])}"),
        ("Duration", f"{d['installments']} months from {d['start'].strftime('%d.%m.%Y')}"),
        ("Monthly rate", f"{d['currency']} {money(d['installment'])}"),
        ("Interest p.a.", pct(d["customer_rate"])),
        ("1st payment", d["first_payment"].strftime("%d.%m.%Y")),
    ]
    if leasing or d["balloon_rv"]:
        terms.append(("Final value", f"{d['currency']} {money(d['balloon_rv'])}"))
    y = H - 40 * mm
    for label, value in terms:
        cv.drawString(25 * mm, y, label + ":"); cv.drawString(85 * mm, y, value); y -= 6 * mm
    cv.drawString(25 * mm, 60 * mm, "Signed ______________________        ______________________")
    cv.drawString(25 * mm, 20 * mm, f"Contract ref. {d['contract_id']} ({d['source_system']})   Sheet 2")
    cv.save()


# ------------------------------------------------------------- scan effects
def scanify(path, rng, strength="light", cut_page2=False, drop_page2=False):
    """Turn a vector PDF into an image-only, scan-like PDF."""
    pdf = pdfium.PdfDocument(str(path))
    dpi = {"light": 130, "heavy": 70}[strength]
    pages = []
    for i in range(len(pdf)):
        if drop_page2 and i == 1:
            continue
        img = pdf[i].render(scale=dpi / 72).to_pil().convert("L")
        if cut_page2 and i == 1:                       # right part of the page lost in the scan
            w, h = img.size
            img.paste(255, (int(w * 0.62), 0, w, h))
        angle = rng.uniform(-1.2, 1.2) if strength == "light" else rng.uniform(-3.5, 3.5)
        img = img.rotate(angle, resample=Image.BICUBIC, expand=False, fillcolor=255)
        img = img.filter(ImageFilter.GaussianBlur(0.6 if strength == "light" else 1.6))
        noise = Image.effect_noise(img.size, 18 if strength == "light" else 45)
        img = Image.blend(img, noise, 0.06 if strength == "light" else 0.18)
        if strength == "heavy":
            img = img.point(lambda p: min(255, int(p * 0.9 + 40)))   # washed out
        buf = io.BytesIO(); img.save(buf, "JPEG", quality=55 if strength == "light" else 25)
        pages.append(Image.open(io.BytesIO(buf.getvalue())))
    pdf.close()
    pages[0].save(str(path), "PDF", resolution=dpi, save_all=True, append_images=pages[1:])


# ------------------------------------------------------------------- main
def fallback_row(pdf_file, doc, defect):
    """What a correct extraction reads from the document (empty where unreadable)."""
    row = dict(pdf_file=pdf_file, contract_number=doc["contract_id"], customer_number=doc["customer_id"],
               vehicle_make=BRAND_NAMES.get(doc["brand"], doc["brand"]),
               vehicle_type=f"{SEGMENT_NAMES.get(doc['segment'], doc['segment'])}, {'new' if doc['new_used'] == 'N' else 'used'}",
               financed_amount=f"{doc['financed_amount']:.2f}", monthly_installment=f"{doc['installment']:.2f}",
               customer_rate=f"{doc['customer_rate']:.2f}",
               balloon_rv=f"{doc['balloon_rv']:.2f}" if (doc["product"] != "STFIN" or doc["balloon_rv"]) else "",
               extraction_quality="good")
    if defect in ("clean_scan",):
        row["extraction_quality"] = "scan"
    if defect == "poor_scan":
        row.update(financed_amount="", monthly_installment="", customer_rate="", balloon_rv="", extraction_quality="poor")
    if defect == "field_cut_off":
        row.update(financed_amount="", monthly_installment="", customer_rate="", balloon_rv="", extraction_quality="partial")
    if defect == "page_missing":
        row.update(financed_amount="", monthly_installment="", customer_rate="", balloon_rv="", extraction_quality="partial")
    return row


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--contracts", default=Path(CONTRACTS_FILE), type=Path)
    ap.add_argument("--cashflows", default=Path(CASHFLOWS_FILE), type=Path)
    ap.add_argument("--count", default=60, type=int, help="number of documents (default 60)")
    ap.add_argument("--seed", default=42, type=int)
    ap.add_argument("--out", default=REPO_ROOT / "data", type=Path)
    args = ap.parse_args()
    for label, p in (("contracts", args.contracts), ("cash flows", args.cashflows)):
        if not p.is_file():
            raise SystemExit(f"Source file for {label} not found: {p}\nSet CONTRACTS_FILE / CASHFLOWS_FILE at the top of this script.")

    rng = random.Random(args.seed)
    cands = candidates(read_csv(args.contracts), read_csv(args.cashflows))
    print(f"{len(cands)} validated contracts available")
    if len(cands) < args.count + 5:
        raise SystemExit("Not enough validated contracts for this --count.")
    rows = plan(cands, args.count, rng)

    # old template for the oldest contracts among the clean and defect documents
    by_age = sorted(rows, key=lambda r: r[0]["start"])
    old_ids = {r[0]["contract_id"] for r in by_age[: round(OLD_TEMPLATE_SHARE * len(rows))]}

    pdf_dir, gt_dir = args.out / "pdfs", args.out / "ground_truth"
    if pdf_dir.exists():
        shutil.rmtree(pdf_dir)
    pdf_dir.mkdir(parents=True); gt_dir.mkdir(parents=True, exist_ok=True)

    used = {r[0]["contract_id"] for r in rows}
    donors = [c for c in cands if c["contract_id"] not in used]
    truth, fallback = [], []
    for t, defect, action, prio in rows:
        donor = rng.choice(donors) if defect == "wrong_document" else None
        doc, gt = apply_defect(t, defect, donor, rng)
        pdf_file = f"{t['contract_id']}_{t['source_system']}.pdf"       # named after the contract it is attached to
        template = "old" if t["contract_id"] in old_ids else ("lease" if doc["product"] != "STFIN" else "loan")
        (render_old if template == "old" else render_modern)(doc, pdf_dir / pdf_file)
        if defect in ("clean_scan", "poor_scan", "field_cut_off", "page_missing"):
            scanify(pdf_dir / pdf_file, rng, strength="heavy" if defect == "poor_scan" else "light",
                    cut_page2=defect == "field_cut_off", drop_page2=defect == "page_missing")
        truth.append(dict(pdf_file=pdf_file, contract_id=t["contract_id"], source_system=t["source_system"],
                          template=template, product=t["product"], defect_type=defect, field=gt["field"],
                          system_value=gt["system_value"], pdf_value=gt["pdf_value"],
                          expected_action=action, expected_priority=prio, note=gt["note"]))
        fallback.append(fallback_row(pdf_file, doc, defect))

    truth.sort(key=lambda r: r["pdf_file"]); fallback.sort(key=lambda r: r["pdf_file"])
    for path, data in ((gt_dir / "doc_check_ground_truth.csv", truth),
                       (SEEDS / "doc_check_ground_truth.csv", truth),
                       (gt_dir / "pdf_extractions_fallback.csv", fallback)):
        with path.open("w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, list(data[0]), delimiter=","); w.writeheader(); w.writerows(data)

    print(f"{len(rows)} PDFs -> {pdf_dir}")
    print(f"ground truth -> {gt_dir / 'doc_check_ground_truth.csv'}")
    print(f"fallback extraction -> {gt_dir / 'pdf_extractions_fallback.csv'}")
    for defect, n in Counter(r["defect_type"] for r in truth).items():
        print(f"  {defect:<28} {n}")
    print(f"  templates: {dict(Counter(r['template'] for r in truth))}")
    print(f"  products:  loan {sum(r['product'] == 'STFIN' for r in truth)}, leasing {sum(r['product'] != 'STFIN' for r in truth)}")


if __name__ == "__main__":
    main()
