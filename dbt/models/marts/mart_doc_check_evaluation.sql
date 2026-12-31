-- Evaluation of the document-check agent (feature 05, PROJECT_SPEC 9.6).
-- One row per PDF of the ground truth: expected action vs what the pipeline and
-- the agent did. MATCH documents never reach the agent and count as NO_TASK.
-- A view, so a new agent run shows up without a dbt build.
{{ config(materialized='view') }}

with ground_truth as (
    select * from {{ ref('doc_check_ground_truth') }}
),

candidates as (
    select pdf_file, candidate_status from {{ ref('mart_doc_check_candidates') }}
),

latest_task as (
    select *
    from {{ source('ops', 'review_queue') }}
    qualify row_number() over (partition by pdf_file order by created_at desc) = 1
),

joined as (
    select
        g.pdf_file,
        g.contract_id,
        g.template,
        g.product,
        g.defect_type,
        g.field,
        g.expected_action,
        nullif(g.expected_priority, '')                    as expected_priority,
        c.candidate_status,
        t.task_id,
        t.root_cause,
        t.team,
        t.priority,
        t.status                                           as task_status,
        t.reason,
        t.confidence,
        t.decided_by,
        case
            when c.candidate_status is null      then 'NOT_IN_MART'
            when c.candidate_status = 'MATCH'    then 'NO_TASK'
            when t.task_id is null               then 'NOT_DECIDED'
            else t.action
        end                                                as agent_action
    from ground_truth as g
    left join candidates as c on c.pdf_file = g.pdf_file
    left join latest_task as t on t.pdf_file = g.pdf_file
)

select
    *,
    agent_action = expected_action                         as action_correct,
    case when expected_priority is not null and agent_action = expected_action
         then priority = expected_priority end             as priority_correct,
    -- an unnecessary review: nothing (or an explanation) was expected
    expected_action in ('NO_TASK', 'NO_ACTION_EXPLAINED')
        and agent_action in ('DISCREPANCY_REVIEW', 'DOCUMENT_VERIFICATION') as false_positive,
    -- a missed review: a review or verification was expected, nothing was opened
    expected_action in ('DISCREPANCY_REVIEW', 'DOCUMENT_VERIFICATION')
        and agent_action in ('NO_TASK', 'NO_ACTION_EXPLAINED')           as false_negative,
    agent_action = 'NOT_DECIDED'                           as pending
from joined
