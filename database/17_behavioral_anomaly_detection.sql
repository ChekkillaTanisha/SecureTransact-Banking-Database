/*
  SECURETRANSACT 2.0 - FILE 17
  BEHAVIOURAL ANOMALY DETECTION
  Target: MySQL 8.0.16+

  Run after:
    - Original SecureTransact schema and sample data
    - File 12: fraud intelligence foundation
    - File 13: realistic fraud scenarios
    - File 14/15/16: earlier detection modules (recommended)

  PURPOSE
  Compare a transaction with the sending account's own previous activity.
  This is different from fixed-threshold detection: what is unusual for one
  customer may be normal for another.

  IMPORTANT
  - Uses successful transactions only.
  - Baseline uses the 90 days BEFORE each transaction, excluding the current row.
  - Requires at least 5 prior successful transactions for amount baselines.
  - Rules are investigative signals, not proof of fraud.
  - Amount comparisons are within the same currency; no FX conversion occurs.
*/

USE secure_transact_db;

-- Each execution is recorded as its own detection run.
INSERT INTO fraud_detection_runs (rule_set_version, run_status, started_at)
VALUES ('BEHAVIOURAL_ANOMALY_V1.0', 'RUNNING', CURRENT_TIMESTAMP(6));

SET @run_id = LAST_INSERT_ID();

-- ============================================================
-- RULE 1: UNUSUALLY LARGE PAYMENT FOR THIS ACCOUNT
-- ============================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
WITH historical_baseline AS
(
    SELECT
        current_tx.transaction_id,
        current_tx.sender_account_id,
        current_tx.currency_id,
        current_tx.amount AS current_amount,
        current_tx.transaction_time,
        COUNT(history_tx.transaction_id) AS historical_txn_count,
        AVG(history_tx.amount) AS historical_avg_amount,
        STDDEV_POP(history_tx.amount) AS historical_stddev_amount
    FROM transactions AS current_tx
    JOIN transactions AS history_tx
      ON history_tx.sender_account_id = current_tx.sender_account_id
     AND history_tx.currency_id = current_tx.currency_id
     AND history_tx.transaction_status = 'Success'
     AND history_tx.transaction_time >= current_tx.transaction_time - INTERVAL 90 DAY
     AND history_tx.transaction_time < current_tx.transaction_time
    WHERE current_tx.transaction_status = 'Success'
      AND current_tx.sender_account_id IS NOT NULL
    GROUP BY
        current_tx.transaction_id,
        current_tx.sender_account_id,
        current_tx.currency_id,
        current_tx.amount,
        current_tx.transaction_time
)
SELECT
    @run_id,
    hb.transaction_id,
    'BEHAVIOURAL_AMOUNT_SPIKE_90D',
    'AMOUNT_ABOVE_CUSTOMER_BASELINE',
    CASE
        WHEN hb.current_amount >= hb.historical_avg_amount * 5 THEN 'HIGH'
        ELSE 'MEDIUM'
    END,
    JSON_OBJECT(
        'account_id', hb.sender_account_id,
        'currency_id', hb.currency_id,
        'current_amount', hb.current_amount,
        'historical_window_days', 90,
        'historical_transaction_count', hb.historical_txn_count,
        'historical_average_amount', ROUND(hb.historical_avg_amount, 2),
        'historical_stddev_amount', ROUND(hb.historical_stddev_amount, 2),
        'average_multiplier', ROUND(
            hb.current_amount / NULLIF(hb.historical_avg_amount, 0), 2
        ),
        'detection_condition', 'amount >= 2x average AND amount > average + 3 standard deviations'
    ),
    CURRENT_TIMESTAMP(6)
FROM historical_baseline AS hb
WHERE hb.historical_txn_count >= 5
  AND hb.historical_avg_amount > 0
  AND hb.current_amount >= hb.historical_avg_amount * 2
  AND hb.current_amount >
      hb.historical_avg_amount + (3 * COALESCE(hb.historical_stddev_amount, 0));

-- ============================================================
-- RULE 2: FIRST-TIME COUNTERPARTY AFTER ESTABLISHED ACTIVITY
-- ============================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    current_tx.transaction_id,
    'FIRST_TIME_COUNTERPARTY_90D',
    'NEW_PAYMENT_COUNTERPARTY',
    'LOW',
    JSON_OBJECT(
        'sender_account_id', current_tx.sender_account_id,
        'receiver_account_id', current_tx.receiver_account_id,
        'currency_id', current_tx.currency_id,
        'transaction_amount', current_tx.amount,
        'prior_outgoing_transaction_count', sender_history.prior_txn_count,
        'lookback_days', 90
    ),
    CURRENT_TIMESTAMP(6)
FROM transactions AS current_tx
JOIN
(
    SELECT
        anchor.transaction_id,
        COUNT(prior.transaction_id) AS prior_txn_count
    FROM transactions AS anchor
    JOIN transactions AS prior
      ON prior.sender_account_id = anchor.sender_account_id
     AND prior.transaction_status = 'Success'
     AND prior.transaction_time < anchor.transaction_time
     AND prior.transaction_time >= anchor.transaction_time - INTERVAL 90 DAY
    WHERE anchor.transaction_status = 'Success'
      AND anchor.sender_account_id IS NOT NULL
    GROUP BY anchor.transaction_id
    HAVING COUNT(prior.transaction_id) >= 5
) AS sender_history
  ON sender_history.transaction_id = current_tx.transaction_id
WHERE current_tx.transaction_status = 'Success'
  AND current_tx.receiver_account_id IS NOT NULL
  AND current_tx.receiver_account_id <> current_tx.sender_account_id
  AND NOT EXISTS
  (
      SELECT 1
      FROM transactions AS previous_payee
      WHERE previous_payee.sender_account_id = current_tx.sender_account_id
        AND previous_payee.receiver_account_id = current_tx.receiver_account_id
        AND previous_payee.transaction_status = 'Success'
        AND previous_payee.transaction_time < current_tx.transaction_time
        AND previous_payee.transaction_time >= current_tx.transaction_time - INTERVAL 90 DAY
  );

-- ============================================================
-- RULE 3: UNUSUAL TRANSACTION HOUR FOR THE ACCOUNT
-- ============================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    current_tx.transaction_id,
    'UNUSUAL_HOUR_FOR_ACCOUNT_90D',
    'TRANSACTION_OUTSIDE_HISTORICAL_ACTIVE_HOURS',
    'LOW',
    JSON_OBJECT(
        'account_id', current_tx.sender_account_id,
        'transaction_hour', HOUR(current_tx.transaction_time),
        'historical_transaction_count', hour_history.history_count,
        'lookback_days', 90,
        'explanation', 'No successful outgoing transaction was recorded in this hour during the lookback period'
    ),
    CURRENT_TIMESTAMP(6)
FROM transactions AS current_tx
JOIN
(
    SELECT
        anchor.transaction_id,
        COUNT(history.transaction_id) AS history_count,
        SUM(HOUR(history.transaction_time) = HOUR(anchor.transaction_time)) AS same_hour_count
    FROM transactions AS anchor
    JOIN transactions AS history
      ON history.sender_account_id = anchor.sender_account_id
     AND history.transaction_status = 'Success'
     AND history.transaction_time < anchor.transaction_time
     AND history.transaction_time >= anchor.transaction_time - INTERVAL 90 DAY
    WHERE anchor.transaction_status = 'Success'
      AND anchor.sender_account_id IS NOT NULL
    GROUP BY anchor.transaction_id, anchor.transaction_time
    HAVING COUNT(history.transaction_id) >= 10
) AS hour_history
  ON hour_history.transaction_id = current_tx.transaction_id
WHERE current_tx.transaction_status = 'Success'
  AND hour_history.same_hour_count = 0;

-- ============================================================
-- COMPLETE THE RUN
-- ============================================================

UPDATE fraud_detection_runs
SET run_status = 'COMPLETED',
    completed_at = CURRENT_TIMESTAMP(6),
    transactions_evaluated =
    (
        SELECT COUNT(*)
        FROM transactions
        WHERE transaction_status = 'Success'
    ),
    alerts_created =
    (
        SELECT COUNT(*)
        FROM fraud_indicators
        WHERE run_id = @run_id
    )
WHERE run_id = @run_id;

-- ============================================================
-- OUTPUT 1: RUN SUMMARY
-- ============================================================

SELECT
    run_id,
    rule_set_version,
    run_status,
    started_at,
    completed_at,
    transactions_evaluated,
    alerts_created
FROM fraud_detection_runs
WHERE run_id = @run_id;

-- ============================================================
-- OUTPUT 2: INDICATORS BY RULE AND SEVERITY
-- ============================================================

SELECT
    rule_code,
    severity,
    COUNT(*) AS indicator_count,
    COUNT(DISTINCT transaction_id) AS transactions_flagged
FROM fraud_indicators
WHERE run_id = @run_id
GROUP BY rule_code, severity
ORDER BY
    FIELD(severity, 'CRITICAL', 'HIGH', 'MEDIUM', 'LOW'),
    indicator_count DESC;

-- ============================================================
-- OUTPUT 3: DETAILED EVIDENCE
-- ============================================================

SELECT
    fi.indicator_id,
    t.transaction_reference,
    t.sender_account_id,
    t.receiver_account_id,
    c.currency_code,
    t.amount,
    t.transaction_time,
    fi.rule_code,
    fi.indicator_type,
    fi.severity,
    fi.evidence,
    fi.review_status
FROM fraud_indicators AS fi
JOIN transactions AS t
  ON t.transaction_id = fi.transaction_id
JOIN currencies AS c
  ON c.currency_id = t.currency_id
WHERE fi.run_id = @run_id
ORDER BY
    FIELD(fi.severity, 'CRITICAL', 'HIGH', 'MEDIUM', 'LOW'),
    t.transaction_time;

-- ============================================================
-- OUTPUT 4: ACCOUNTS WITH MULTIPLE BEHAVIOURAL SIGNALS
-- ============================================================

SELECT
    t.sender_account_id AS account_id,
    COUNT(DISTINCT fi.transaction_id) AS flagged_transactions,
    COUNT(*) AS total_indicators,
    SUM(fi.severity = 'HIGH') AS high_severity_indicators,
    SUM(fi.severity = 'MEDIUM') AS medium_severity_indicators,
    SUM(fi.severity = 'LOW') AS low_severity_indicators
FROM fraud_indicators AS fi
JOIN transactions AS t
  ON t.transaction_id = fi.transaction_id
WHERE fi.run_id = @run_id
  AND t.sender_account_id IS NOT NULL
GROUP BY t.sender_account_id
ORDER BY
    high_severity_indicators DESC,
    medium_severity_indicators DESC,
    total_indicators DESC;
