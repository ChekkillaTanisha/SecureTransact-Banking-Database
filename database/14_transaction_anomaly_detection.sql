USE secure_transact_db;

-- ==========================================================
-- FILE 14: TRANSACTION ANOMALY DETECTION
-- MySQL 8.0.16+
--
-- Prerequisites:
--   1. Original SecureTransact schema and sample data
--   2. File 12: fraud intelligence foundation
--   3. File 13: realistic fraud scenarios
--
-- This file creates a new detection run each time it is executed.
-- Findings are indicators for review, NOT proof of fraud.
-- Thresholds below are illustrative and should be calibrated.
-- ==========================================================

-- Create a detection-run record.
INSERT INTO fraud_detection_runs (rule_set_version, run_status)
VALUES ('TXN_ANOMALY_V1.0', 'RUNNING');

SET @run_id = LAST_INSERT_ID();

-- ==========================================================
-- RULE 1: TRANSACTION VELOCITY
-- 3 or more successful outgoing transactions from one account
-- within a rolling 5-minute window.
-- ==========================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    t.transaction_id,
    'TXN_VELOCITY_5M',
    'HIGH_TRANSACTION_FREQUENCY',
    CASE WHEN velocity.txn_count >= 5 THEN 'HIGH' ELSE 'MEDIUM' END,
    JSON_OBJECT(
        'sender_account_id', t.sender_account_id,
        'currency_id', t.currency_id,
        'window_minutes', 5,
        'transactions_in_window', velocity.txn_count,
        'threshold', 3
    ),
    CURRENT_TIMESTAMP
FROM transactions t
JOIN (
    SELECT
        current_txn.transaction_id,
        COUNT(*) AS txn_count
    FROM transactions current_txn
    JOIN transactions window_txn
      ON window_txn.sender_account_id = current_txn.sender_account_id
     AND window_txn.currency_id = current_txn.currency_id
     AND window_txn.transaction_status = 'Success'
     AND window_txn.transaction_time
         BETWEEN current_txn.transaction_time - INTERVAL 5 MINUTE
             AND current_txn.transaction_time
    WHERE current_txn.transaction_status = 'Success'
      AND current_txn.sender_account_id IS NOT NULL
    GROUP BY current_txn.transaction_id
    HAVING COUNT(*) >= 3
) velocity
  ON velocity.transaction_id = t.transaction_id
WHERE NOT EXISTS (
    SELECT 1
    FROM fraud_indicators existing
    WHERE existing.run_id = @run_id
      AND existing.transaction_id = t.transaction_id
      AND existing.rule_code = 'TXN_VELOCITY_5M'
);

-- ==========================================================
-- RULE 2: REPEATED SMALL TRANSFERS
-- 3 or more successful transfers below INR 5,000 between the
-- same sender/receiver pair within a rolling 60-minute window.
-- Currency is part of the grouping to avoid mixed-currency sums.
-- ==========================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    t.transaction_id,
    'REPEATED_SMALL_TRANSFERS_1H',
    'REPEATED_LOW_VALUE_TRANSFERS',
    'MEDIUM',
    JSON_OBJECT(
        'sender_account_id', t.sender_account_id,
        'receiver_account_id', t.receiver_account_id,
        'currency_id', t.currency_id,
        'transaction_amount', t.amount,
        'window_minutes', 60,
        'small_transfer_threshold', 5000,
        'matching_transactions', pattern.match_count
    ),
    CURRENT_TIMESTAMP
FROM transactions t
JOIN (
    SELECT
        current_txn.transaction_id,
        COUNT(*) AS match_count
    FROM transactions current_txn
    JOIN transactions matching_txn
      ON matching_txn.sender_account_id = current_txn.sender_account_id
     AND matching_txn.receiver_account_id = current_txn.receiver_account_id
     AND matching_txn.currency_id = current_txn.currency_id
     AND matching_txn.transaction_status = 'Success'
     AND matching_txn.amount < 5000
     AND matching_txn.transaction_time
         BETWEEN current_txn.transaction_time - INTERVAL 60 MINUTE
             AND current_txn.transaction_time
    WHERE current_txn.transaction_status = 'Success'
      AND current_txn.sender_account_id IS NOT NULL
      AND current_txn.receiver_account_id IS NOT NULL
      AND current_txn.amount < 5000
    GROUP BY current_txn.transaction_id
    HAVING COUNT(*) >= 3
) pattern
  ON pattern.transaction_id = t.transaction_id
WHERE NOT EXISTS (
    SELECT 1
    FROM fraud_indicators existing
    WHERE existing.run_id = @run_id
      AND existing.transaction_id = t.transaction_id
      AND existing.rule_code = 'REPEATED_SMALL_TRANSFERS_1H'
);

-- ==========================================================
-- RULE 3: CUMULATIVE OUTFLOW
-- Successful outgoing transactions that fall within a rolling
-- one-hour window where the account's total outflow reaches
-- INR 20,000 (or the equivalent nominal amount in its currency).
-- Currency is kept separate; no FX conversion is assumed.
-- ==========================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    t.transaction_id,
    'CUMULATIVE_OUTFLOW_1H',
    'HIGH_CUMULATIVE_OUTFLOW',
    CASE WHEN totals.outflow_total >= 50000 THEN 'HIGH' ELSE 'MEDIUM' END,
    JSON_OBJECT(
        'sender_account_id', t.sender_account_id,
        'currency_id', t.currency_id,
        'window_minutes', 60,
        'outflow_total', totals.outflow_total,
        'threshold', 20000,
        'transactions_in_window', totals.txn_count
    ),
    CURRENT_TIMESTAMP
FROM transactions t
JOIN (
    SELECT
        current_txn.transaction_id,
        SUM(window_txn.amount) AS outflow_total,
        COUNT(*) AS txn_count
    FROM transactions current_txn
    JOIN transactions window_txn
      ON window_txn.sender_account_id = current_txn.sender_account_id
     AND window_txn.currency_id = current_txn.currency_id
     AND window_txn.transaction_status = 'Success'
     AND window_txn.transaction_time
         BETWEEN current_txn.transaction_time - INTERVAL 60 MINUTE
             AND current_txn.transaction_time
    WHERE current_txn.transaction_status = 'Success'
      AND current_txn.sender_account_id IS NOT NULL
    GROUP BY current_txn.transaction_id
    HAVING SUM(window_txn.amount) >= 20000
) totals
  ON totals.transaction_id = t.transaction_id
WHERE NOT EXISTS (
    SELECT 1
    FROM fraud_indicators existing
    WHERE existing.run_id = @run_id
      AND existing.transaction_id = t.transaction_id
      AND existing.rule_code = 'CUMULATIVE_OUTFLOW_1H'
);

-- ==========================================================
-- RULE 4: RAPID ONWARD TRANSFER
-- Detects an outgoing transaction where the sender account
-- received funds within the preceding 60 minutes, the latest
-- such receipt was within 30 minutes, and the outgoing amount
-- is at least 70% of the incoming amount accumulated in that
-- 60-minute period. Same currency only.
-- ==========================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    outgoing.transaction_id,
    'RAPID_ONWARD_TRANSFER',
    'POSSIBLE_PASS_THROUGH_ACTIVITY',
    'HIGH',
    JSON_OBJECT(
        'intermediary_account_id', outgoing.sender_account_id,
        'currency_id', outgoing.currency_id,
        'outgoing_amount', outgoing.amount,
        'incoming_total_60m', inbound.incoming_total,
        'latest_incoming_at', inbound.latest_incoming_at,
        'minutes_since_latest_incoming',
            TIMESTAMPDIFF(MINUTE, inbound.latest_incoming_at,
                          outgoing.transaction_time),
        'outgoing_to_incoming_ratio',
            ROUND(outgoing.amount / NULLIF(inbound.incoming_total, 0), 4),
        'minimum_ratio', 0.70
    ),
    CURRENT_TIMESTAMP
FROM transactions outgoing
JOIN (
    SELECT
        out_txn.transaction_id,
        SUM(in_txn.amount) AS incoming_total,
        MAX(in_txn.transaction_time) AS latest_incoming_at
    FROM transactions out_txn
    JOIN transactions in_txn
      ON in_txn.receiver_account_id = out_txn.sender_account_id
     AND in_txn.currency_id = out_txn.currency_id
     AND in_txn.transaction_status = 'Success'
     AND in_txn.transaction_time
         BETWEEN out_txn.transaction_time - INTERVAL 60 MINUTE
             AND out_txn.transaction_time
    WHERE out_txn.transaction_status = 'Success'
      AND out_txn.sender_account_id IS NOT NULL
      AND out_txn.receiver_account_id IS NOT NULL
    GROUP BY out_txn.transaction_id
    HAVING MAX(in_txn.transaction_time)
               >= MAX(out_txn.transaction_time) - INTERVAL 30 MINUTE
       AND SUM(in_txn.amount) > 0
       AND MAX(out_txn.amount) / SUM(in_txn.amount) >= 0.70
) inbound
  ON inbound.transaction_id = outgoing.transaction_id
WHERE NOT EXISTS (
    SELECT 1
    FROM fraud_indicators existing
    WHERE existing.run_id = @run_id
      AND existing.transaction_id = outgoing.transaction_id
      AND existing.rule_code = 'RAPID_ONWARD_TRANSFER'
);

-- ==========================================================
-- MARK THIS RUN AS COMPLETED
-- ==========================================================

UPDATE fraud_detection_runs
SET run_status = 'COMPLETED',
    completed_at = CURRENT_TIMESTAMP
WHERE run_id = @run_id;

-- ==========================================================
-- OUTPUT 1: DETECTION RUN SUMMARY
-- ==========================================================

SELECT
    run_id,
    rule_set_version,
    run_status,
    started_at,
    completed_at
FROM fraud_detection_runs
WHERE run_id = @run_id;

-- ==========================================================
-- OUTPUT 2: INDICATOR COUNTS BY RULE AND SEVERITY
-- ==========================================================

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

-- ==========================================================
-- OUTPUT 3: TRANSACTION-LEVEL EVIDENCE
-- ==========================================================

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
FROM fraud_indicators fi
JOIN transactions t
  ON t.transaction_id = fi.transaction_id
JOIN currencies c
  ON c.currency_id = t.currency_id
WHERE fi.run_id = @run_id
ORDER BY
    FIELD(fi.severity, 'CRITICAL', 'HIGH', 'MEDIUM', 'LOW'),
    t.transaction_time;

-- ==========================================================
-- OUTPUT 4: HIGH-RISK ACCOUNTS TO REVIEW
-- ==========================================================

SELECT
    account_id,
    COUNT(DISTINCT transaction_id) AS flagged_transactions,
    COUNT(*) AS total_indicators,
    SUM(severity = 'HIGH') AS high_severity_indicators,
    SUM(severity = 'CRITICAL') AS critical_severity_indicators
FROM (
    SELECT
        fi.transaction_id,
        fi.severity,
        t.sender_account_id AS account_id
    FROM fraud_indicators fi
    JOIN transactions t
      ON t.transaction_id = fi.transaction_id
    WHERE fi.run_id = @run_id
      AND t.sender_account_id IS NOT NULL

    UNION ALL

    SELECT
        fi.transaction_id,
        fi.severity,
        t.receiver_account_id AS account_id
    FROM fraud_indicators fi
    JOIN transactions t
      ON t.transaction_id = fi.transaction_id
    WHERE fi.run_id = @run_id
      AND t.receiver_account_id IS NOT NULL
) account_signals
GROUP BY account_id
ORDER BY
    critical_severity_indicators DESC,
    high_severity_indicators DESC,
    total_indicators DESC;