"""All SQL used by the app, in one place."""
from config import table

# Key of a contract as used for propagation; falls back to record_id for empty keys.
_CONTRACT_KEY = "coalesce(contract_id || '|' || source_system, record_id)"


def kpis() -> str:
    q = table("int_dq_quarantine")
    return f"""
        with own as (
            select distinct {_CONTRACT_KEY} as k from {q} where record_type = 'contract'
        ),
        via_cf as (
            select distinct contract_id || '|' || source_system as k
            from {q}
            where record_type = 'cashflow' and contract_id is not null and source_system is not null
        )
        select
            (select count(*) from {table('int_contracts_corrected')}) as contracts_total,
            (select count(*) from {table('int_contracts_valid')})     as contracts_valid,
            (select count(*) from {table('int_cashflows_corrected')}) as cashflows_total,
            (select count(*) from {table('int_cashflows_valid')})     as cashflows_valid,
            (select count(*) from own)                                as contracts_own_findings,
            (select count(*) from via_cf where k not in (select k from own)) as contracts_via_cashflows,
            (select max(reporting_date) from {table('int_contracts_corrected')}) as reporting_date,
            (select max(detected_at) from {q})                                   as last_check
    """


def triggered_rules() -> str:
    """One row per triggered rule x source system."""
    return f"""
        with failures as (
            select * from {table('int_dq_contract_failures')}
            union all
            select * from {table('int_dq_cashflow_failures')}
        ),
        contracts_per_source as (
            select source_system, count(*) as contracts
            from {table('int_contracts_corrected')}
            group by 1
        ),
        agg as (
            select
                f.rule_id,
                f.source_system,
                count(distinct coalesce(f.contract_id || '|' || f.source_system, f.record_id)) as affected_contracts,
                count(distinct case when f.record_type = 'cashflow' then f.record_id end) as affected_cashflows,
                array_to_string(array_slice(array_agg(distinct f.failed_value), 0, 3), ', ') as example_values
            from failures f
            group by 1, 2
        )
        select
            a.rule_id,
            r.description,
            r.record_type,
            r.action,
            a.source_system,
            a.affected_contracts,
            round(a.affected_contracts * 100.0 / nullif(c.contracts, 0), 3) as pct_of_source_contracts,
            a.affected_cashflows,
            a.example_values
        from agg a
        join {table('dq_rules')} r on a.rule_id = r.rule_id
        left join contracts_per_source c on a.source_system = c.source_system
        order by a.affected_contracts desc, a.rule_id, a.source_system
    """


def rules_without_findings() -> str:
    return f"""
        select r.rule_id, r.description, r.record_type, r.action
        from {table('dq_rules')} r
        where r.rule_id not in (
            select rule_id from {table('int_dq_contract_failures')}
            union
            select rule_id from {table('int_dq_cashflow_failures')}
        )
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
