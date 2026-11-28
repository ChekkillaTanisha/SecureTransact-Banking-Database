/*
  SECURETRANSACT 2.0 - FILE 18
  INTELLIGENT TRANSACTION RISK SCORING ENGINE
  Target: MySQL 8.0.16+

  Prerequisites:
    - Original SecureTransact schema and sample data
    - File 12: fraud intelligence foundation
    - Files 13-17: scenario data and detection modules

  PURPOSE
  Combine recent fraud indicators into an explainable 0-100 transaction
  risk score so investigators can prioritize review.

  SCORING DESIGN
    CRITICAL indicator = 35 points
    HIGH indicator     = 25 points
    MEDIUM indicator   = 15 points
    LOW indicator      =  8 points
    Each additional distinct rule = 5 corroboration points
    Final score is capped at 100.

  IMPORTANT
  - Rule-based decision support; not an ML prediction or proof of fraud.
  - The strongest severity for each rule is counted once per transaction.
  - Indicators detected in the configured lookback window are considered.
  - Every execution creates a new detection run and an auditable assessment
    snapshot, using the table structure created by File 12.
  - Calibrate weights against labelled investigation outcomes before use.
*/

USE secure_transact_db;

-- ------------------------------------------------------------
-- CONFIGURATION
-- ------------------------------------------------------------
SET @assessment_lookback_days = 30;
SET @scoring_version = 'RISK_SCORE_V1.1';

-- ------------------------------------------------------------
-- CREATE A RUN RECORD
-- ------------------------------------------------------------
INSERT INTO fraud_detection_runs
    (rule_set_version, run_status, started_at)
VALUES
    ('INTELLIGENT_RISK_SCORING_V1.1', 'RUNNING', CURRENT_TIMESTAMP(6));

SET @run_id = LAST_INSERT_ID();

-- ------------------------------------------------------------
-- BUILD ONE SEVERITY WEIGHT PER TRANSACTION AND DISTINCT RULE
-- ------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS tmp_transaction_rule_scores;

CREATE TEMPORARY TABLE tmp_transaction_rule_scores
(
    transaction_id INT NOT NULL,
    rule_code VARCHAR(50) NOT NULL,
    max_severity_points INT NOT NULL,
    indicator_count INT NOT NULL,
    PRIMARY KEY (transaction_id, rule_code)
) ENGINE=InnoDB;

INSERT INTO tmp_transaction_rule_scores
(
    transaction_id,
    rule_code,
    max_severity_points,
    indicator_count
)
SELECT
    fi.transaction_id,
    fi.rule_code,
    MAX(
        CASE fi.severity
            WHEN 'CRITICAL' THEN 35
            WHEN 'HIGH'     THEN 25
            WHEN 'MEDIUM'   THEN 15
            WHEN 'LOW'      THEN 8
            ELSE 0
        END
    ) AS max_severity_points,
    COUNT(*) AS indicator_count
FROM fraud_indicators AS fi
WHERE fi.detected_at >= DATE_SUB(
          CURRENT_TIMESTAMP(6), INTERVAL @assessment_lookback_days DAY
      )
  AND fi.detected_at <= CURRENT_TIMESTAMP(6)
GROUP BY
    fi.transaction_id,
    fi.rule_code;

-- ------------------------------------------------------------
-- CALCULATE ONE SCORE PER TRANSACTION
-- ------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS tmp_transaction_risk_scores;

CREATE TEMPORARY TABLE tmp_transaction_risk_scores
(
    transaction_id INT NOT NULL PRIMARY KEY,
    base_score INT NOT NULL,
    distinct_rule_count INT NOT NULL,
    indicator_count INT NOT NULL,
    corroboration_points INT NOT NULL,
    final_score INT NOT NULL
) ENGINE=InnoDB;

INSERT INTO tmp_transaction_risk_scores
(
    transaction_id,
    base_score,
    distinct_rule_count,
    indicator_count,
    corroboration_points,
    final_score
)
SELECT
    grouped_scores.transaction_id,
    grouped_scores.base_score,
    grouped_scores.distinct_rule_count,
    grouped_scores.indicator_count,
    grouped_scores.corroboration_points,
    LEAST(
        100,
        grouped_scores.base_score + grouped_scores.corroboration_points
    ) AS final_score
FROM
(
    SELECT
        transaction_id,
        SUM(max_severity_points) AS base_score,
        COUNT(*) AS distinct_rule_count,
        SUM(indicator_count) AS indicator_count,
        GREATEST(COUNT(*) - 1, 0) * 5 AS corroboration_points
    FROM tmp_transaction_rule_scores
    GROUP BY transaction_id
) AS grouped_scores;

-- ------------------------------------------------------------
-- SAVE AUDITABLE ASSESSMENT SNAPSHOTS
-- IMPORTANT: File 12 already creates this table. Its schema includes
-- run_id, scoring_version and score_explanation. Do not redefine it here.
-- A new row is saved for each transaction in each scoring run.
-- ------------------------------------------------------------
INSERT INTO transaction_risk_assessments
(
    run_id,
    transaction_id,
    risk_score,
    risk_level,
    scoring_version,
    assessed_at,
    score_explanation
)
SELECT
    @run_id,
    scored.transaction_id,
    scored.final_score,
    CASE
        WHEN scored.final_score >= 80 THEN 'CRITICAL'
        WHEN scored.final_score >= 60 THEN 'HIGH'
        WHEN scored.final_score >= 35 THEN 'MEDIUM'
        ELSE 'LOW'
    END AS risk_level,
    @scoring_version,
    CURRENT_TIMESTAMP(6),
    JSON_OBJECT(
        'assessment_window_days', @assessment_lookback_days,
        'base_score', scored.base_score,
        'distinct_rule_count', scored.distinct_rule_count,
        'indicator_count', scored.indicator_count,
        'corroboration_points', scored.corroboration_points,
        'final_score', scored.final_score,
        'rule_breakdown',
        (
            SELECT JSON_ARRAYAGG(
                JSON_OBJECT(
                    'rule_code', rule_score.rule_code,
                    'severity_points', rule_score.max_severity_points,
                    'indicator_count', rule_score.indicator_count
                )
            )
            FROM tmp_transaction_rule_scores AS rule_score
            WHERE rule_score.transaction_id = scored.transaction_id
        )
    ) AS score_explanation
FROM tmp_transaction_risk_scores AS scored;

-- ------------------------------------------------------------
-- COMPLETE THE SCORING RUN
-- ------------------------------------------------------------
UPDATE fraud_detection_runs
SET
    run_status = 'COMPLETED',
    completed_at = CURRENT_TIMESTAMP(6),
    transactions_evaluated = (
        SELECT COUNT(DISTINCT transaction_id)
        FROM tmp_transaction_risk_scores
    ),
    alerts_created = (
        SELECT COUNT(*)
        FROM transaction_risk_assessments
        WHERE run_id = @run_id
    )
WHERE run_id = @run_id;

-- ------------------------------------------------------------
-- OUTPUT 1: THIS RUN'S RISK DISTRIBUTION
-- Filter by run_id so previous assessments do not contaminate the totals.
-- ------------------------------------------------------------
SELECT
    tra.risk_level,
    COUNT(*) AS transaction_count,
    ROUND(AVG(tra.risk_score), 2) AS average_risk_score,
    MAX(tra.risk_score) AS highest_risk_score
FROM transaction_risk_assessments AS tra
WHERE tra.run_id = @run_id
GROUP BY tra.risk_level
ORDER BY FIELD(tra.risk_level, 'CRITICAL', 'HIGH', 'MEDIUM', 'LOW');

-- ------------------------------------------------------------
-- OUTPUT 2: PRIORITIZED TRANSACTION INVESTIGATION QUEUE
-- ------------------------------------------------------------
SELECT
    tra.assessment_id,
    t.transaction_reference,
    t.sender_account_id,
    t.receiver_account_id,
    c.currency_code,
    t.amount,
    t.transaction_time,
    tra.risk_score,
    tra.risk_level,
    JSON_EXTRACT(tra.score_explanation, '$.distinct_rule_count')
        AS distinct_rule_count,
    JSON_EXTRACT(tra.score_explanation, '$.indicator_count')
        AS indicator_count,
    JSON_EXTRACT(tra.score_explanation, '$.corroboration_points')
        AS corroboration_points,
    tra.assessed_at,
    tra.score_explanation
FROM transaction_risk_assessments AS tra
JOIN transactions AS t
  ON t.transaction_id = tra.transaction_id
JOIN currencies AS c
  ON c.currency_id = t.currency_id
WHERE tra.run_id = @run_id
ORDER BY
    tra.risk_score DESC,
    t.transaction_time DESC
LIMIT 100;

-- ------------------------------------------------------------
-- OUTPUT 3: ACCOUNTS WITH THE HIGHEST AGGREGATE RISK IN THIS RUN
-- ------------------------------------------------------------
SELECT
    t.sender_account_id AS account_id,
    COUNT(DISTINCT tra.transaction_id) AS assessed_transactions,
    SUM(tra.risk_level = 'CRITICAL') AS critical_transactions,
    SUM(tra.risk_level = 'HIGH') AS high_risk_transactions,
    ROUND(AVG(tra.risk_score), 2) AS average_transaction_risk,
    MAX(tra.risk_score) AS highest_transaction_risk,
    SUM(tra.risk_score) AS aggregate_risk_points
FROM transaction_risk_assessments AS tra
JOIN transactions AS t
  ON t.transaction_id = tra.transaction_id
WHERE tra.run_id = @run_id
  AND t.sender_account_id IS NOT NULL
GROUP BY t.sender_account_id
ORDER BY
    critical_transactions DESC,
    high_risk_transactions DESC,
    aggregate_risk_points DESC
LIMIT 50;

-- ------------------------------------------------------------
-- OUTPUT 4: EXPLAIN WHY EACH TRANSACTION WAS SCORED
-- ------------------------------------------------------------
SELECT
    tra.transaction_id,
    t.transaction_reference,
    tra.risk_score,
    tra.risk_level,
    rule_scores.rule_code,
    rule_scores.max_severity_points,
    rule_scores.indicator_count AS hits_for_rule
FROM transaction_risk_assessments AS tra
JOIN transactions AS t
  ON t.transaction_id = tra.transaction_id
JOIN tmp_transaction_rule_scores AS rule_scores
  ON rule_scores.transaction_id = tra.transaction_id
WHERE tra.run_id = @run_id
ORDER BY
    tra.risk_score DESC,
    rule_scores.max_severity_points DESC,
    tra.transaction_id;

-- ------------------------------------------------------------
-- CLEAN UP SESSION TEMPORARY TABLES
-- ------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS tmp_transaction_rule_scores;
DROP TEMPORARY TABLE IF EXISTS tmp_transaction_risk_scores;
