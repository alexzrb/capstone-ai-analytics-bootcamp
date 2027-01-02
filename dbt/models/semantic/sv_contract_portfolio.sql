-- Semantic view of the contract portfolio (feature 07), read by Cortex Analyst.
-- The body is Snowflake's CREATE SEMANTIC VIEW syntax (from TABLES on), not a select;
-- dbt adds CREATE OR REPLACE SEMANTIC VIEW. A warning "extraneous input 'TABLES'" is expected.
-- Active = contract_status_code '0'. Metric scopes: docs/features/07-semantic-view-chat.md
{{ config(materialized='semantic_view', tags=['published']) }}

TABLES (
    contracts AS {{ ref('fct_contract') }}
        PRIMARY KEY (contract_key, reporting_date)
        WITH SYNONYMS ('portfolio', 'leases', 'loans', 'financing contracts')
        COMMENT = 'One row per validated leasing or financing contract per reporting month (final data only)',
    customers AS {{ ref('dim_customer') }}
        PRIMARY KEY (customer_id)
        WITH SYNONYMS ('borrowers', 'lessees', 'clients')
        COMMENT = 'One row per customer of a validated contract',
    customer_groups AS {{ ref('sv_grain_customer_group') }}
        PRIMARY KEY (customer_group_id)
        WITH SYNONYMS ('groups of connected clients', 'customer groups')
        COMMENT = 'One row per customer group; a customer without a group is its own group',
    dealers AS {{ ref('sv_grain_dealer') }}
        PRIMARY KEY (dealer_id)
        WITH SYNONYMS ('dealers', 'sales partners')
        COMMENT = 'One row per dealer that brought in a contract',
    product_groups AS {{ ref('financial_product_groups') }}
        PRIMARY KEY (financial_product_group_code)
        COMMENT = 'Financial product groups (operating lease, finance lease, standard financing)',
    statuses AS {{ ref('contract_statuses') }}
        PRIMARY KEY (contract_status_code)
        COMMENT = 'Contract status: 0 active, 1 inactive',
    segments AS {{ ref('asset_type_segments') }}
        PRIMARY KEY (asset_type_segment_code)
        COMMENT = 'Asset type segments (passenger car, van, commercial vehicle, bus, other)',
    new_used AS {{ ref('new_used_types') }}
        PRIMARY KEY (new_used_code)
        COMMENT = 'New or used vehicle',
    borrower_types AS {{ ref('borrower_types') }}
        PRIMARY KEY (borrower_type_code)
        COMMENT = 'Borrower types (corporate fleet, retail private, retail small business, corporate dealer)'
)

RELATIONSHIPS (
    contract_to_customer       AS contracts (customer_id) REFERENCES customers,
    customer_to_group          AS customers (customer_group_id) REFERENCES customer_groups,
    customer_to_borrower_type  AS customers (borrower_type_code) REFERENCES borrower_types,
    contract_to_dealer         AS contracts (dealer_id) REFERENCES dealers,
    contract_to_product_group  AS contracts (financial_product_group_code) REFERENCES product_groups,
    contract_to_status         AS contracts (contract_status_code) REFERENCES statuses,
    contract_to_segment        AS contracts (asset_type_segment_code) REFERENCES segments,
    contract_to_new_used       AS contracts (new_used_code) REFERENCES new_used
)

FACTS (
    -- facts of another table can only be aggregated as semantic expressions (facts or
    -- dimensions), not as physical columns: exposure is exposed here as a fact first
    PRIVATE contracts.exposure_amount AS exposure
        COMMENT = 'Exposure of the contract (see fct_contract.exposure)',
    PRIVATE contracts.active_financed_amount AS
        CASE WHEN contracts.contract_status_code = '0' THEN contracts.financed_amount END
        COMMENT = 'Financed amount of active contracts (basis of acquisition volume)',
    PRIVATE customers.customer_exposure AS SUM(contracts.exposure_amount)
        COMMENT = 'Exposure per customer',
    PRIVATE customer_groups.group_exposure AS SUM(customers.customer_exposure)
        COMMENT = 'Exposure per customer group',
    PRIVATE dealers.dealer_acquisition_volume AS SUM(contracts.active_financed_amount)
        COMMENT = 'Acquisition volume (financed amount of active contracts) per dealer'
)

DIMENSIONS (
    -- contract
    contracts.contract_id AS contracts.contract_id
        WITH SYNONYMS ('contract number') COMMENT = 'Contract number',
    contracts.product_group_code AS contracts.financial_product_group_code
        COMMENT = 'Financial product group code: OPLEA, OLOPT, FILEA, FLOPT, STFIN',
    contracts.product_type AS
        CASE WHEN contracts.financial_product_group_code = 'STFIN' THEN 'financing' ELSE 'leasing' END
        WITH SYNONYMS ('business line', 'leasing or financing')
        COMMENT = 'financing (standard financing, STFIN) or leasing (all lease products)',
    contracts.contract_status_code AS contracts.contract_status_code
        COMMENT = 'Contract status code: 0 active, 1 inactive',
    contracts.currency_code AS contracts.currency_code
        COMMENT = 'Contract currency (ISO code)',
    contracts.brand_code AS contracts.brand_code
        WITH SYNONYMS ('make', 'brand') COMMENT = 'Vehicle brand code (anonymised)',
    contracts.asset_type_segment_code AS contracts.asset_type_segment_code
        COMMENT = 'Asset type segment code: PC, VA, CV, BU, OO',
    contracts.new_used_code AS contracts.new_used_code
        COMMENT = 'N new, U used',
    contracts.rv_guarantee_flag AS contracts.rv_guarantee_flag
        COMMENT = 'Residual value guarantee: B brand partner, N no residual value, T third party, U unguaranteed',
    contracts.restructuring_flag AS contracts.restructuring_flag
        COMMENT = 'Y if the contract was restructured',
    contracts.maturity_bucket AS contracts.maturity_bucket
        WITH SYNONYMS ('maturity', 'time to maturity')
        COMMENT = 'Remaining term at the reporting date: matured, within 12 months, 1-3 years, over 3 years',
    contracts.start_year AS contracts.start_year COMMENT = 'Year the contract started',
    contracts.end_year AS contracts.end_year WITH SYNONYMS ('maturity year') COMMENT = 'Year the contract ends',
    contracts.start_date AS contracts.start_date COMMENT = 'Contract start date',
    contracts.end_date AS contracts.end_date WITH SYNONYMS ('maturity date') COMMENT = 'Contract end date',
    contracts.acquisition_date AS contracts.acquisition_date COMMENT = 'Date the contract was acquired (new business)',
    contracts.acquisition_month AS DATE_TRUNC('month', contracts.acquisition_date)
        WITH SYNONYMS ('vintage', 'new business month')
        COMMENT = 'Month of acquisition (first day of the month)',
    contracts.reporting_date AS contracts.reporting_date COMMENT = 'Reporting date the data represents',
    -- labels from the code lists
    product_groups.product_group_name AS product_groups.financial_product_group_name
        WITH SYNONYMS ('product') COMMENT = 'Name of the financial product group',
    statuses.contract_status_name AS statuses.contract_status_name COMMENT = 'Active or Inactive',
    segments.asset_type_segment_name AS segments.asset_type_segment_name
        WITH SYNONYMS ('asset type', 'vehicle type') COMMENT = 'Name of the asset type segment',
    new_used.new_used_name AS new_used.new_used_name COMMENT = 'New or Used',
    -- customer, group, dealer
    customers.customer_id AS customers.customer_id WITH SYNONYMS ('customer number') COMMENT = 'Customer number',
    customers.borrower_type_code AS customers.borrower_type_code COMMENT = 'Borrower type code: CF, RP, RSB, CD',
    customers.borrower_country_code AS customers.borrower_country_code COMMENT = 'Country of the borrower',
    borrower_types.borrower_type_name AS borrower_types.borrower_type_name
        WITH SYNONYMS ('customer type', 'customer segment') COMMENT = 'Name of the borrower type',
    customer_groups.customer_group_id AS customer_groups.customer_group_id
        WITH SYNONYMS ('group') COMMENT = 'Customer group number',
    dealers.dealer_id AS dealers.dealer_id WITH SYNONYMS ('dealer') COMMENT = 'Dealer number'
)

METRICS (
    contracts.total_net_book_value AS
        SUM(CASE WHEN contracts.contract_status_code = '0' THEN contracts.net_book_value END)
        WITH SYNONYMS ('NBV', 'book value', 'net book value', 'outstanding')
        COMMENT = 'Net book value of active contracts (inactive contracts excluded: their delivered book value is not reliable)',
    contracts.total_delinquent_amount AS SUM(contracts.delinquent_amount)
        WITH SYNONYMS ('arrears', 'overdue amount', 'delinquencies', 'past due amount')
        COMMENT = 'Overdue amount of all contracts, inactive included (they are delivered because they hold unpaid amounts)',
    contracts.total_exposure AS SUM(contracts.exposure)
        WITH SYNONYMS ('exposure', 'risk exposure', 'total exposure')
        COMMENT = 'Exposure of all contracts: net book value + overdue for active contracts, overdue only for inactive ones',
    contracts.active_contracts AS
        COUNT(CASE WHEN contracts.contract_status_code = '0' THEN contracts.contract_key END)
        WITH SYNONYMS ('number of contracts', 'contract count', 'contracts acquired')
        COMMENT = 'Number of active contracts; by acquisition month it is the number of contracts acquired',
    contracts.active_customers AS
        COUNT(DISTINCT CASE WHEN contracts.contract_status_code = '0' THEN contracts.customer_id END)
        WITH SYNONYMS ('number of customers', 'customer count')
        COMMENT = 'Number of customers with at least one active contract',
    contracts.acquisition_volume AS SUM(contracts.active_financed_amount)
        WITH SYNONYMS ('new business volume', 'new business', 'volume acquired', 'financed amount', 'investment')
        COMMENT = 'Financed amount (sales price - down payment) of active contracts; the investment of the captive. Use with acquisition_month for new business per month',
    contracts.total_nominal_margin AS
        SUM(CASE WHEN contracts.contract_status_code = '0' THEN contracts.nominal_margin END)
        WITH SYNONYMS ('margin', 'interest income', 'profit', 'earnings')
        COMMENT = 'Customer payments minus financed amount of active contracts; nominal, before funding costs and without discounting',
    contracts.payment_multiple AS
        SUM(CASE WHEN contracts.contract_status_code = '0' THEN contracts.customer_payments END)
        / NULLIF(SUM(contracts.active_financed_amount), 0)
        WITH SYNONYMS ('payment ratio', 'payback multiple', 'payments to investment')
        COMMENT = 'Customer payments divided by financed amount of active contracts, e.g. 1.12 means customers pay back 112 percent of the investment',
    contracts.weighted_avg_customer_rate AS
        SUM(CASE WHEN contracts.contract_status_code = '0' THEN contracts.customer_rate * contracts.financed_amount END)
        / NULLIF(SUM(contracts.active_financed_amount), 0)
        WITH SYNONYMS ('average rate', 'average interest rate', 'average customer rate')
        COMMENT = 'Average customer interest rate in percent of active contracts, weighted by financed amount',
    customer_groups.hhi_customer_group_exposure AS
        SUM(customer_groups.group_exposure * customer_groups.group_exposure)
        / NULLIF(SUM(customer_groups.group_exposure) * SUM(customer_groups.group_exposure), 0)
        WITH SYNONYMS ('customer concentration', 'group concentration', 'Herfindahl index of customer groups')
        COMMENT = 'Herfindahl index of exposure over customer groups: sum of squared shares, from near 0 (spread) to 1 (one group)',
    dealers.hhi_dealer_acquisition_volume AS
        SUM(dealers.dealer_acquisition_volume * dealers.dealer_acquisition_volume)
        / NULLIF(SUM(dealers.dealer_acquisition_volume) * SUM(dealers.dealer_acquisition_volume), 0)
        WITH SYNONYMS ('dealer concentration', 'Herfindahl index of dealers')
        COMMENT = 'Herfindahl index of acquisition volume over dealers: sum of squared shares, from near 0 (spread) to 1 (one dealer)'
)

COMMENT = 'Contract portfolio of the capstone: exposure, book value, delinquencies, new business and concentration'

AI_SQL_GENERATION 'All figures are final: only reporting months with a FINAL release are published. The data holds one snapshot per reporting month (reporting_date). Unless the question asks for a trend or names a month, filter to the latest reporting_date, because amounts and counts must not be summed across months. Active contracts are those with contract_status_code 0. Net book value counts active contracts only; delinquent amount and exposure count all contracts. Exposure is net book value plus overdue amount for active contracts and the overdue amount only for inactive contracts. Amounts are in contract currency and summed without currency conversion; mention this when amounts are summed. Each reporting month is a portfolio snapshot: acquisitions of older months are understated because ended, paid-off contracts are not delivered, so describe acquisition figures as the current book by vintage. Customer payments are the instalments of the full schedule plus the residual value / balloon; the investment is the financed amount (sales price minus down payment, metric acquisition_volume); nominal margin is customer payments minus financed amount and payment multiple is customer payments divided by financed amount. These count active contracts only, are nominal (no funding costs, no discounting) and are not currency-converted. For concentration use the Herfindahl metrics; a value near 0 means the portfolio is spread, near 1 that it is concentrated.'
