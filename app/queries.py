"""All SQL used by the app, in one place."""
from config import ops_table, table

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


def latest_release() -> str:
    return f"""
        select release_id, reporting_date, version, status, quarantine_share_pct,
               threshold_pct, open_items, gate_result, published_at, published_by,
               finalised_at, finalised_by
        from {ops_table('releases')}
        order by published_at desc
        limit 1
    """


def release_history() -> str:
    return f"""
        select release_id, reporting_date, version, status, contracts_total,
               contracts_quarantined, quarantine_share_pct, threshold_pct,
               open_items, published_at
        from {ops_table('releases')}
        order by published_at
    """


# ----------------------------------------------------------------- review queue

CORRECTABLE_RULES = {"C01", "C02", "C03", "C04", "C05", "C06", "C07", "C08", "C09", "C10", "C12"}


def review_items() -> str:
    """One row per quarantine item (contract x rule) with its latest decision."""
    d = ops_table("dq_decisions")
    return f"""
        with items as (
            select
                item_key, contract_key, contract_id, source_system, rule_id, rule_description,
                any_value(record_type)                                   as record_type,
                count(*)                                                 as records,
                max(detected_at)                                         as detected_at,
                listagg(distinct column_name, ', ')                      as columns,
                array_to_string(array_slice(array_agg(distinct failed_value), 0, 3), ', ') as failed_values
            from {table('int_dq_quarantine')}
            group by 1, 2, 3, 4, 5, 6
        ),
        latest as (
            select *
            from {d}
            qualify row_number() over (partition by item_key order by proposed_at desc) = 1
        )
        select
            i.*,
            l.decision_type,
            l.status          as decision_status,
            l.proposed_by,
            l.decided_by,
            l.decided_at,
            case
                when l.status is null or l.status = 'REJECTED' then 'OPEN'
                when l.status = 'PROPOSED' then 'PROPOSED'
                when l.decision_type = 'TICKET' then 'TICKET'
                when i.detected_at > l.decided_at then 'APPROVED · still failing'
                else 'APPROVED · effective after next build'
            end as item_status
        from items i
        left join latest l on i.item_key = l.item_key
        order by i.rule_id, i.contract_key
    """


def proposed_decisions() -> str:
    return f"""
        select decision_id, item_key, contract_id, source_system, rule_id, decision_type,
               column_name, old_value, new_value, reason, valid_until, proposed_by, proposed_at
        from {ops_table('dq_decisions')}
        where status = 'PROPOSED'
        order by proposed_at
    """


def recent_decisions() -> str:
    return f"""
        select contract_id, source_system, rule_id, decision_type, column_name, old_value,
               new_value, reason, status, proposed_by, proposed_at, decided_by, decided_at
        from {ops_table('dq_decisions')}
        where status in ('APPROVED', 'REJECTED')
        order by decided_at desc
        limit 50
    """


def insert_decision() -> str:
    return f"""
        insert into {ops_table('dq_decisions')}
            (decision_id, item_key, contract_key, contract_id, source_system, rule_id,
             decision_type, column_name, old_value, new_value, reason, valid_until,
             status, reporting_date, proposed_by, proposed_at)
        select ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'PROPOSED', ?, current_user(),
               current_timestamp()::timestamp_ntz
    """


def decide() -> str:
    return f"""
        update {ops_table('dq_decisions')}
           set status = ?, decided_by = current_user(), decided_at = current_timestamp()::timestamp_ntz
         where decision_id = ? and status = 'PROPOSED'
    """


def agent_log() -> str:
    return f"""
        select created_at, agent, pattern_key, items, classification, decision_type,
               new_value, confidence, guardrail_result, guardrail_details, action,
               llm_model, llm_response:reason::varchar as reason, run_id
        from {ops_table('agent_action_log')}
        order by created_at desc
        limit 200
    """


def agent_evaluation() -> str:
    return f"""
        select *
        from {table('mart_agent_evaluation')}
        order by run_at desc, test_case, rule_id
    """


def agent_acceptance() -> str:
    """Reviewer decisions on agent proposals (all live runs, also real data)."""
    return f"""
        select status, decision_type, count(*) as proposals
        from {ops_table('dq_decisions')}
        where proposed_by = 'DQ_AGENT'
        group by 1, 2
        order by 1, 2
    """
