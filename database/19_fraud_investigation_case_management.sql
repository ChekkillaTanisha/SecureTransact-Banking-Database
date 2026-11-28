
/*
  SECURETRANSACT 2.0 - FILE 19
  FRAUD INVESTIGATION CASE MANAGEMENT
  Target: MySQL 8.0.16+

  Uses the EXISTING tables:
    - fraud_cases
    - fraud_case_transactions
    - fraud_case_activity
    - transaction_risk_assessments

  PURPOSE
  Convert high-risk transaction assessments into trackable
  investigation cases.

  BUSINESS RULES
    - HIGH and CRITICAL transactions qualify for investigation.
    - One case is created per transaction.
    - Existing cases are not duplicated.
    - Cases can be assigned to employees.
    - Case activities are recorded for audit purposes.
    - Risk scores are review signals, not proof of fraud.
*/

USE secure_transact_db;

-- ============================================================
-- CONFIGURATION
-- ============================================================

SET @minimum_case_risk_score = 60;
SET @file19_started_at = CURRENT_TIMESTAMP(6);


-- ============================================================
-- STEP 1: FIND THE LATEST RISK ASSESSMENT PER TRANSACTION
-- ============================================================

DROP TEMPORARY TABLE IF EXISTS tmp_latest_transaction_risk;

CREATE TEMPORARY TABLE tmp_latest_transaction_risk
(
    transaction_id INT NOT NULL PRIMARY KEY,
    assessment_id BIGINT NOT NULL,
    risk_score DECIMAL(5,2) NOT NULL,
    risk_level VARCHAR(10) NOT NULL,
    score_explanation JSON NULL,
    assessed_at DATETIME(6) NOT NULL
) ENGINE=InnoDB;

INSERT INTO tmp_latest_transaction_risk
(
    transaction_id,
    assessment_id,
    risk_score,
    risk_level,
    score_explanation,
    assessed_at
)
SELECT
    tra.transaction_id,
    tra.assessment_id,
    tra.risk_score,
    tra.risk_level,
    tra.score_explanation,
    tra.assessed_at
FROM transaction_risk_assessments AS tra
INNER JOIN
(
    SELECT
        transaction_id,
        MAX(assessment_id) AS latest_assessment_id
    FROM transaction_risk_assessments
    GROUP BY transaction_id
) AS latest
    ON latest.latest_assessment_id = tra.assessment_id;


-- ============================================================
-- STEP 2: IDENTIFY TRANSACTIONS THAT NEED INVESTIGATION
--
-- We only select transactions that:
--   1. Have a HIGH or CRITICAL risk score.
--   2. Are not already linked to an investigation case.
--   3. Do not already have a case reference.
--
-- The case reference is generated from the transaction ID.
-- ============================================================

DROP TEMPORARY TABLE IF EXISTS tmp_file19_case_candidates;

CREATE TEMPORARY TABLE tmp_file19_case_candidates
(
    transaction_id INT NOT NULL PRIMARY KEY,
    assessment_id BIGINT NOT NULL,
    risk_score DECIMAL(5,2) NOT NULL,
    risk_level VARCHAR(10) NOT NULL,
    case_reference VARCHAR(30) NOT NULL
) ENGINE=InnoDB;

INSERT INTO tmp_file19_case_candidates
(
    transaction_id,
    assessment_id,
    risk_score,
    risk_level,
    case_reference
)
SELECT
    ltr.transaction_id,
    ltr.assessment_id,
    ltr.risk_score,
    ltr.risk_level,
    CONCAT('FC-TX-', ltr.transaction_id)
FROM tmp_latest_transaction_risk AS ltr
WHERE ltr.risk_score >= @minimum_case_risk_score

  AND NOT EXISTS
  (
      SELECT 1
      FROM fraud_case_transactions AS fct
      WHERE fct.transaction_id = ltr.transaction_id
  )

  AND NOT EXISTS
  (
      SELECT 1
      FROM fraud_cases AS fc
      WHERE fc.case_reference =
            CONCAT('FC-TX-', ltr.transaction_id)
  );


-- ============================================================
-- STEP 3: CREATE INVESTIGATION CASES
--
-- IMPORTANT:
-- Your existing fraud_cases table has:
-- case_reference, case_type, priority, case_status,
-- case_summary and assigned_employee_id.
--
-- We use those existing columns instead of creating new ones.
--
-- OTHER is used because a risk score alone cannot confirm
-- whether the transaction involves a scam, card fraud,
-- account takeover or another specific fraud category.
-- ============================================================

INSERT INTO fraud_cases
(
    case_reference,
    case_type,
    priority,
    case_status,
    case_summary
)
SELECT
    candidate.case_reference,
    'OTHER',
    candidate.risk_level,
    'OPEN',
    CONCAT(
        'Automatically opened from risk assessment. ',
        'Transaction ID: ', candidate.transaction_id,
        '; Assessment ID: ', candidate.assessment_id,
        '; Risk score: ', candidate.risk_score,
        '; Risk level: ', candidate.risk_level,
        '. Investigator review required.'
    )
FROM tmp_file19_case_candidates AS candidate;


-- ============================================================
-- STEP 4: CONNECT CASES WITH THEIR TRANSACTIONS
--
-- This uses your existing fraud_case_transactions table.
--
-- Relationship:
-- fraud_cases -> fraud_case_transactions -> transactions
-- ============================================================

INSERT INTO fraud_case_transactions
(
    case_id,
    transaction_id,
    relevance_note
)
SELECT
    fc.case_id,
    candidate.transaction_id,
    CONCAT(
        'Linked automatically from risk assessment ',
        candidate.assessment_id,
        '. Risk score: ',
        candidate.risk_score,
        '; risk level: ',
        candidate.risk_level
    )
FROM tmp_file19_case_candidates AS candidate
JOIN fraud_cases AS fc
    ON fc.case_reference = candidate.case_reference
WHERE NOT EXISTS
(
    SELECT 1
    FROM fraud_case_transactions AS existing_link
    WHERE existing_link.case_id = fc.case_id
      AND existing_link.transaction_id = candidate.transaction_id
);


-- ============================================================
-- STEP 5: RECORD CASE CREATION IN ACTIVITY HISTORY
--
-- Every new case gets an audit history entry.
-- ============================================================

INSERT INTO fraud_case_activity
(
    case_id,
    employee_id,
    activity_type,
    activity_details,
    activity_time
)
SELECT
    fc.case_id,
    NULL,
    'CASE_CREATED',
    CONCAT(
        'Investigation case created automatically. ',
        'Reference: ', fc.case_reference,
        '; Transaction ID: ', candidate.transaction_id,
        '; Risk score: ', candidate.risk_score,
        '; Risk level: ', candidate.risk_level
    ),
    CURRENT_TIMESTAMP(6)
FROM tmp_file19_case_candidates AS candidate
JOIN fraud_cases AS fc
    ON fc.case_reference = candidate.case_reference
WHERE NOT EXISTS
(
    SELECT 1
    FROM fraud_case_activity AS activity
    WHERE activity.case_id = fc.case_id
      AND activity.activity_type = 'CASE_CREATED'
);


-- ============================================================
-- OUTPUT 1: CASE CREATION SUMMARY
-- ============================================================

SELECT
    COUNT(*) AS total_cases,

    SUM(case_status = 'OPEN') AS open_cases,

    SUM(case_status = 'UNDER_REVIEW') AS under_review_cases,

    SUM(case_status = 'ESCALATED') AS escalated_cases,

    SUM(priority = 'CRITICAL') AS critical_cases,

    SUM(priority = 'HIGH') AS high_priority_cases,

    SUM(assigned_employee_id IS NULL) AS unassigned_cases

FROM fraud_cases;


-- ============================================================
-- OUTPUT 2: INVESTIGATION WORK QUEUE
-- Highest priority cases appear first.
-- ============================================================

SELECT
    fc.case_id,
    fc.case_reference,
    fc.case_type,
    fc.priority,
    fc.case_status,

    t.transaction_reference,
    t.sender_account_id,
    t.receiver_account_id,
    c.currency_code,
    t.amount,
    t.transaction_time,

    ltr.risk_score,
    ltr.risk_level,

    fc.assigned_employee_id,

    CONCAT(e.first_name, ' ', e.last_name)
        AS assigned_investigator,

    fc.opened_at,
    fc.case_summary

FROM fraud_cases AS fc

JOIN fraud_case_transactions AS fct
    ON fct.case_id = fc.case_id

JOIN transactions AS t
    ON t.transaction_id = fct.transaction_id

JOIN currencies AS c
    ON c.currency_id = t.currency_id

LEFT JOIN tmp_latest_transaction_risk AS ltr
    ON ltr.transaction_id = t.transaction_id

LEFT JOIN employees AS e
    ON e.employee_id = fc.assigned_employee_id

WHERE fc.case_status NOT IN ('CLOSED', 'DISMISSED')

ORDER BY
    FIELD(fc.priority, 'CRITICAL', 'HIGH', 'MEDIUM', 'LOW'),
    fc.opened_at ASC;


-- ============================================================
-- OUTPUT 3: CASE WORKLOAD BY INVESTIGATOR
-- Unassigned cases are also displayed.
-- ============================================================

SELECT

    COALESCE(
        CONCAT(e.first_name, ' ', e.last_name),
        'UNASSIGNED'
    ) AS investigator,

    COUNT(DISTINCT fc.case_id) AS total_active_cases,

    SUM(fc.priority = 'CRITICAL') AS critical_cases,

    SUM(fc.priority = 'HIGH') AS high_priority_cases,

    SUM(fc.case_status = 'ESCALATED') AS escalated_cases

FROM fraud_cases AS fc

LEFT JOIN employees AS e
    ON e.employee_id = fc.assigned_employee_id

WHERE fc.case_status NOT IN ('CLOSED', 'DISMISSED')

GROUP BY
    fc.assigned_employee_id,
    e.first_name,
    e.last_name

ORDER BY
    critical_cases DESC,
    escalated_cases DESC,
    total_active_cases DESC;


-- ============================================================
-- OUTPUT 4: CASE STATUS AND PRIORITY ANALYSIS
-- ============================================================

SELECT
    priority,
    case_status,
    COUNT(*) AS total_cases

FROM fraud_cases

GROUP BY
    priority,
    case_status

ORDER BY
    FIELD(priority, 'CRITICAL', 'HIGH', 'MEDIUM', 'LOW'),
    total_cases DESC;


-- ============================================================
-- OUTPUT 5: CASE ACTIVITY TIMELINE
-- Shows the history of actions performed on cases.
-- ============================================================

SELECT
    activity.activity_id,
    fc.case_reference,
    activity.case_id,
    activity.activity_type,
    activity.activity_details,
    activity.activity_time,
    activity.employee_id,

    CONCAT(e.first_name, ' ', e.last_name)
        AS performed_by

FROM fraud_case_activity AS activity

JOIN fraud_cases AS fc
    ON fc.case_id = activity.case_id

LEFT JOIN employees AS e
    ON e.employee_id = activity.employee_id

ORDER BY
    activity.case_id,
    activity.activity_time,
    activity.activity_id;


-- ============================================================
-- MANUAL INVESTIGATOR WORKFLOW EXAMPLES
-- Run these separately when an investigator takes an action.
-- Replace example IDs with valid database values.
-- ============================================================

/*

-- A. ASSIGN A CASE TO AN INVESTIGATOR

SET @case_id = 1;
SET @employee_id = 1;

UPDATE fraud_cases

SET assigned_employee_id = @employee_id,
    case_status = 'UNDER_REVIEW'

WHERE case_id = @case_id
  AND case_status NOT IN ('CLOSED', 'DISMISSED');


INSERT INTO fraud_case_activity
(
    case_id,
    employee_id,
    activity_type,
    activity_details
)
VALUES
(
    @case_id,
    @employee_id,
    'CASE_ASSIGNED',
    CONCAT('Case assigned to employee ID ', @employee_id)
);


-- B. ESCALATE A CASE

UPDATE fraud_cases

SET case_status = 'ESCALATED'

WHERE case_id = @case_id
  AND case_status NOT IN ('CLOSED', 'DISMISSED');


INSERT INTO fraud_case_activity
(
    case_id,
    employee_id,
    activity_type,
    activity_details
)
VALUES
(
    @case_id,
    @employee_id,
    'STATUS_CHANGED',
    'Case escalated for further investigation.'
);


-- C. CLOSE A CASE AFTER INVESTIGATION

UPDATE fraud_cases

SET case_status = 'CLOSED',
    closed_at = CURRENT_TIMESTAMP(6)

WHERE case_id = @case_id
  AND case_status NOT IN ('CLOSED', 'DISMISSED');


INSERT INTO fraud_case_activity
(
    case_id,
    employee_id,
    activity_type,
    activity_details
)
VALUES
(
    @case_id,
    @employee_id,
    'STATUS_CHANGED',
    'Case closed after investigation.'
);

*/


-- ============================================================
-- CLEANUP
-- These are temporary tables, not permanent project tables.
-- ============================================================

DROP TEMPORARY TABLE IF EXISTS tmp_file19_case_candidates;

DROP TEMPORARY TABLE IF EXISTS tmp_latest_transaction_risk;
