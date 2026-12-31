-- Agent evaluation: one row per agent run x ground-truth case.
-- Compares what the DQ steward agent proposed with what a careful reviewer
-- would decide (seed dq_expected_defects), and adds the human decision on the
-- proposal when the run was a live one.
-- A view, so a new agent run shows up without a dbt build.
{{ config(materialized='view') }}

with ground_truth as (
    select
        test_case,
        rule_id,
        nullif(trim(contract_id), '')         as contract_id,
        nullif(trim(source_system), '')       as source_system,
        upper(trim(expected_decision))        as expected_decision,
        nullif(upper(trim(expected_new_value)), '') as expected_new_value,
        note
    from {{ ref('dq_expected_defects') }}
),

proposals as (
    select
        *,
        nullif(trim(contract_id), '')   as contract_id_n,
        nullif(trim(source_system), '') as source_system_n
    from {{ source('ops', 'agent_proposals') }}
    qualify row_number() over (partition by run_id, item_key order by created_at desc) = 1
),

runs as (
    select
        run_id,
        any_value(run_mode)  as run_mode,
        any_value(llm_model) as llm_model,
        min(created_at)      as run_at
    from proposals
    group by run_id
),

joined as (
    select
        r.run_id,
        r.run_mode,
        r.llm_model,
        r.run_at,
        g.test_case,
        g.rule_id,
        g.contract_id,
        g.source_system,
        g.note,
        g.expected_decision,
        g.expected_new_value,
        p.proposal_id,
        p.classification,
        p.decision_type                    as agent_decision,
        upper(trim(p.new_value))           as agent_new_value,
        p.confidence,
        p.reason,
        p.guardrail_result,
        p.guardrail_details,
        p.decision_id
    from runs as r
    cross join ground_truth as g
    left join proposals as p
        on p.run_id = r.run_id
       and p.rule_id = g.rule_id
       and equal_null(p.contract_id_n, g.contract_id)
       and equal_null(p.source_system_n, g.source_system)
)

select
    j.*,
    case
        when j.proposal_id is null          then 'MISSING'   -- case not in the agent's input
        when j.guardrail_result = 'PASSED'  then 'PROPOSED'
        else 'BLOCKED'                                       -- stopped by a guardrail or invalid answer
    end                                                       as proposal_state,
    coalesce(j.guardrail_result = 'PASSED'
             and j.agent_decision = j.expected_decision, false) as decision_match,
    case
        when j.expected_decision = 'CORRECTION'
        then coalesce(j.agent_decision = 'CORRECTION'
                      and j.agent_new_value = j.expected_new_value, false)
    end                                                       as correction_value_match,
    coalesce(j.guardrail_result = 'PASSED'
             and j.agent_decision = 'CORRECTION'
             and j.expected_decision <> 'CORRECTION', false)  as unwanted_correction,
    d.status                                                  as human_status
from joined as j
left join {{ source('ops', 'dq_decisions') }} as d
    on d.decision_id = j.decision_id
