"""All SQL used by the app, in one place."""
from config import table


def kpis() -> str:
    return f"""
        select
            (select count(*) from {table('int_contracts_corrected')}) as contracts_total,
            (select count(*) from {table('int_contracts_valid')})     as contracts_valid,
            (select count(*) from {table('int_cashflows_corrected')}) as cashflows_total,
            (select count(*) from {table('int_cashflows_valid')})     as cashflows_valid,
            (select count(distinct record_id) from {table('int_dq_quarantine')}) as quarantined_records,
            (select max(reporting_date) from {table('int_contracts_corrected')}) as reporting_date,
            (select max(detected_at) from {table('int_dq_quarantine')})          as last_check
    """


def failures_by_rule() -> str:
    return f"""
        select r.rule_id, r.description, r.record_type, r.action,
               count(f.rule_id) as failures
        from {table('dq_rules')} r
        left join (
            select rule_id from {table('int_dq_contract_failures')}
            union all
            select rule_id from {table('int_dq_cashflow_failures')}
        ) f on r.rule_id = f.rule_id
        group by 1, 2, 3, 4
        order by r.rule_id
    """


def quarantine() -> str:
    return f"""
        select reporting_date, record_type, record_id, contract_id, source_system,
               rule_id, rule_description, column_name, failed_value, detected_at
        from {table('int_dq_quarantine')}
        order by rule_id, contract_id
    """


def contract_detail(contract_id: str, source_system: str) -> str:
    cid = contract_id.replace("'", "''")
    src = source_system.replace("'", "''")
    return f"""
        select *
        from {table('int_contracts_corrected')}
        where contract_id = '{cid}' and source_system = '{src}'
    """
