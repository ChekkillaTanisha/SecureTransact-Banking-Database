/*
  SECURETRANSACT 2.0 - FILE 15 (CORRECTED)
  MULE ACCOUNT & SUSPICIOUS NETWORK DETECTION
  Target: MySQL 8.0.16+

  Run after:
    - Original SecureTransact schema and sample/master data
    - File 12: fraud intelligence foundation
    - File 13: realistic fraud scenarios

  PURPOSE
    Detect possible mule-account network patterns:
      1. Fan-in: many distinct senders pay one account.
      2. Pass-through: an account receives from several sources and
         quickly sends a substantial amount onward.
      3. Fan-out: one account rapidly pays many distinct recipients.
      4. Shared device: one device fingerprint is used by multiple accounts.

  IMPORTANT
    - These are investigative signals, not proof of fraud or wrongdoing.
    - Currency is kept separate; this file does not perform FX conversion.
    - Thresholds are illustrative and require calibration before production.
    - Shared devices can be legitimate (family, business, branch or assisted
      banking use).
    - The script creates a new detection run every time it is executed.
*/

USE secure_transact_db;

-- ============================================================
-- START A DETECTION RUN
-- ============================================================

INSERT INTO fraud_detection_runs (rule_set_version, run_status)
VALUES ('MULE_NETWORK_V1.1', 'RUNNING');

SET @run_id = LAST_INSERT_ID();

-- ============================================================
-- RULE 1: FAN-IN / MANY DISTINCT SENDERS
--
-- For each successful incoming transaction, inspect the preceding
-- 24 hours (including that transaction). Flag the anchor transaction
-- when at least 3 distinct sender accounts paid the same receiver
-- in the same currency during that window.
-- ============================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    tx.transaction_id,
    'MULE_FAN_IN_24H',
    'MULTIPLE_INCOMING_SOURCES',
    CASE WHEN net.distinct_senders >= 5 THEN 'HIGH' ELSE 'MEDIUM' END,
    JSON_OBJECT(
        'receiving_account_id', tx.receiver_account_id,
        'currency_id', tx.currency_id,
        'window_hours', 24,
        'distinct_senders', net.distinct_senders,
        'incoming_transaction_count', net.incoming_count,
        'incoming_total', net.incoming_total,
        'rule_threshold_distinct_senders', 3
    ),
    CURRENT_TIMESTAMP(6)
FROM transactions AS tx
JOIN (
    SELECT
        anchor.transaction_id,
        COUNT(DISTINCT incoming.sender_account_id) AS distinct_senders,
        COUNT(*) AS incoming_count,
        SUM(incoming.amount) AS incoming_total
    FROM transactions AS anchor
    JOIN transactions AS incoming
      ON incoming.receiver_account_id = anchor.receiver_account_id
     AND incoming.currency_id = anchor.currency_id
     AND incoming.transaction_status = 'Success'
     AND incoming.sender_account_id IS NOT NULL
     AND incoming.sender_account_id <> incoming.receiver_account_id
     AND incoming.transaction_time BETWEEN
             anchor.transaction_time - INTERVAL 24 HOUR
             AND anchor.transaction_time
    WHERE anchor.transaction_status = 'Success'
      AND anchor.receiver_account_id IS NOT NULL
      AND anchor.sender_account_id IS NOT NULL
      AND anchor.sender_account_id <> anchor.receiver_account_id
    GROUP BY anchor.transaction_id
    HAVING COUNT(DISTINCT incoming.sender_account_id) >= 3
) AS net
  ON net.transaction_id = tx.transaction_id
WHERE NOT EXISTS (
    SELECT 1
    FROM fraud_indicators AS prior
    WHERE prior.run_id = @run_id
      AND prior.transaction_id = tx.transaction_id
      AND prior.rule_code = 'MULE_FAN_IN_24H'
);

-- ============================================================
-- RULE 2: PASS-THROUGH ACCOUNT
--
-- For each successful outgoing transaction, find successful incoming
-- transfers to that sender account during the preceding 24 hours.
-- Incoming transfers must occur strictly BEFORE the outgoing transfer.
-- Flag when there are at least 3 distinct incoming senders, the latest
-- incoming transfer was within 60 minutes, and outgoing amount is at
-- least 70% of the incoming total in the same currency.
-- The finding is attached to the outgoing transaction.
-- ============================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    outgoing.transaction_id,
    'MULE_PASS_THROUGH_24H',
    'POSSIBLE_PASS_THROUGH_ACCOUNT',
    'HIGH',
    JSON_OBJECT(
        'intermediary_account_id', outgoing.sender_account_id,
        'currency_id', outgoing.currency_id,
        'distinct_incoming_sources', flow.distinct_senders,
        'incoming_transaction_count', flow.incoming_count,
        'incoming_total', flow.incoming_total,
        'outgoing_amount', outgoing.amount,
        'latest_incoming_at', flow.latest_incoming_at,
        'minutes_since_latest_incoming',
            TIMESTAMPDIFF(MINUTE, flow.latest_incoming_at,
                          outgoing.transaction_time),
        'outgoing_to_incoming_ratio',
            ROUND(outgoing.amount / NULLIF(flow.incoming_total, 0), 4),
        'lookback_hours', 24,
        'maximum_minutes_since_latest_incoming', 60,
        'minimum_ratio', 0.70
    ),
    CURRENT_TIMESTAMP(6)
FROM transactions AS outgoing
JOIN (
    SELECT
        out_anchor.transaction_id,
        COUNT(DISTINCT incoming.sender_account_id) AS distinct_senders,
        COUNT(*) AS incoming_count,
        SUM(incoming.amount) AS incoming_total,
        MAX(incoming.transaction_time) AS latest_incoming_at
    FROM transactions AS out_anchor
    JOIN transactions AS incoming
      ON incoming.receiver_account_id = out_anchor.sender_account_id
     AND incoming.currency_id = out_anchor.currency_id
     AND incoming.transaction_status = 'Success'
     AND incoming.sender_account_id IS NOT NULL
     AND incoming.sender_account_id <> incoming.receiver_account_id
     AND incoming.transaction_time >=
             out_anchor.transaction_time - INTERVAL 24 HOUR
     AND incoming.transaction_time < out_anchor.transaction_time
    WHERE out_anchor.transaction_status = 'Success'
      AND out_anchor.sender_account_id IS NOT NULL
      AND out_anchor.receiver_account_id IS NOT NULL
      AND out_anchor.sender_account_id <> out_anchor.receiver_account_id
    GROUP BY out_anchor.transaction_id
    HAVING COUNT(DISTINCT incoming.sender_account_id) >= 3
       AND MAX(incoming.transaction_time) >=
             MAX(out_anchor.transaction_time) - INTERVAL 60 MINUTE
       AND SUM(incoming.amount) > 0
       AND MAX(out_anchor.amount) / SUM(incoming.amount) >= 0.70
) AS flow
  ON flow.transaction_id = outgoing.transaction_id
WHERE NOT EXISTS (
    SELECT 1
    FROM fraud_indicators AS prior
    WHERE prior.run_id = @run_id
      AND prior.transaction_id = outgoing.transaction_id
      AND prior.rule_code = 'MULE_PASS_THROUGH_24H'
);

-- ============================================================
-- RULE 3: RAPID FAN-OUT
--
-- For each successful outgoing transaction, inspect the preceding
-- 30 minutes (including that transaction). Flag when at least 3
-- distinct receiving accounts received funds from the same sender
-- in the same currency during that window.
-- ============================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    tx.transaction_id,
    'MULE_FAN_OUT_30M',
    'RAPID_DISTRIBUTION_TO_MULTIPLE_ACCOUNTS',
    CASE WHEN fan.distinct_receivers >= 5 THEN 'HIGH' ELSE 'MEDIUM' END,
    JSON_OBJECT(
        'sending_account_id', tx.sender_account_id,
        'currency_id', tx.currency_id,
        'window_minutes', 30,
        'distinct_receivers', fan.distinct_receivers,
        'outgoing_transaction_count', fan.outgoing_count,
        'outgoing_total', fan.outgoing_total,
        'rule_threshold_distinct_receivers', 3
    ),
    CURRENT_TIMESTAMP(6)
FROM transactions AS tx
JOIN (
    SELECT
        anchor.transaction_id,
        COUNT(DISTINCT outgoing.receiver_account_id) AS distinct_receivers,
        COUNT(*) AS outgoing_count,
        SUM(outgoing.amount) AS outgoing_total
    FROM transactions AS anchor
    JOIN transactions AS outgoing
      ON outgoing.sender_account_id = anchor.sender_account_id
     AND outgoing.currency_id = anchor.currency_id
     AND outgoing.transaction_status = 'Success'
     AND outgoing.receiver_account_id IS NOT NULL
     AND outgoing.receiver_account_id <> outgoing.sender_account_id
     AND outgoing.transaction_time BETWEEN
             anchor.transaction_time - INTERVAL 30 MINUTE
             AND anchor.transaction_time
    WHERE anchor.transaction_status = 'Success'
      AND anchor.sender_account_id IS NOT NULL
      AND anchor.receiver_account_id IS NOT NULL
      AND anchor.sender_account_id <> anchor.receiver_account_id
    GROUP BY anchor.transaction_id
    HAVING COUNT(DISTINCT outgoing.receiver_account_id) >= 3
) AS fan
  ON fan.transaction_id = tx.transaction_id
WHERE NOT EXISTS (
    SELECT 1
    FROM fraud_indicators AS prior
    WHERE prior.run_id = @run_id
      AND prior.transaction_id = tx.transaction_id
      AND prior.rule_code = 'MULE_FAN_OUT_30M'
);

-- ============================================================
-- RULE 4: DEVICE SHARED BY MULTIPLE ACCOUNTS
--
-- Count BOTH sender and receiver accounts associated with transactions
-- recorded against the same device fingerprint in a rolling 24-hour
-- window. A UNION (not COALESCE) is important because a transaction
-- has two account roles and both may be relevant to the device signal.
-- The finding is attached to the transaction carrying the anchor
-- context record.
-- ============================================================

INSERT INTO fraud_indicators
    (run_id, transaction_id, rule_code, indicator_type,
     severity, evidence, detected_at)
SELECT
    @run_id,
    tx.transaction_id,
    'SHARED_DEVICE_MULTI_ACCOUNT_24H',
    'DEVICE_USED_BY_MULTIPLE_ACCOUNTS',
    'MEDIUM',
    JSON_OBJECT(
        'device_fingerprint', device_pattern.device_fingerprint,
        'distinct_accounts', device_pattern.distinct_accounts,
        'window_hours', 24,
        'rule_threshold_distinct_accounts', 3
    ),
    CURRENT_TIMESTAMP(6)
FROM transactions AS tx
JOIN transaction_context AS anchor_context
  ON anchor_context.transaction_id = tx.transaction_id
JOIN (
    SELECT
        account_events.anchor_transaction_id AS transaction_id,
        account_events.device_fingerprint,
        COUNT(DISTINCT account_events.account_id) AS distinct_accounts
    FROM (
        SELECT
            anchor_context.transaction_id AS anchor_transaction_id,
            anchor_context.device_fingerprint,
            account_context.account_id
        FROM transaction_context AS anchor_context
        JOIN transaction_context AS other_context
          ON other_context.device_fingerprint = anchor_context.device_fingerprint
         AND other_context.context_recorded_at BETWEEN
                 anchor_context.context_recorded_at - INTERVAL 24 HOUR
                 AND anchor_context.context_recorded_at
        JOIN transactions AS other_tx
          ON other_tx.transaction_id = other_context.transaction_id
        JOIN (
            SELECT transaction_id, sender_account_id AS account_id
            FROM transactions
            WHERE sender_account_id IS NOT NULL

            UNION

            SELECT transaction_id, receiver_account_id AS account_id
            FROM transactions
            WHERE receiver_account_id IS NOT NULL
        ) AS account_context
          ON account_context.transaction_id = other_tx.transaction_id
        WHERE anchor_context.device_fingerprint IS NOT NULL
    ) AS account_events
    GROUP BY account_events.anchor_transaction_id,
             account_events.device_fingerprint
    HAVING COUNT(DISTINCT account_events.account_id) >= 3
) AS device_pattern
  ON device_pattern.transaction_id = tx.transaction_id
 AND device_pattern.device_fingerprint = anchor_context.device_fingerprint
WHERE tx.transaction_status = 'Success'
  AND NOT EXISTS (
      SELECT 1
      FROM fraud_indicators AS prior
      WHERE prior.run_id = @run_id
        AND prior.transaction_id = tx.transaction_id
        AND prior.rule_code = 'SHARED_DEVICE_MULTI_ACCOUNT_24H'
  );

-- ============================================================
-- COMPLETE THE DETECTION RUN
-- ============================================================

UPDATE fraud_detection_runs
SET run_status = 'COMPLETED',
    completed_at = CURRENT_TIMESTAMP(6),
    transactions_evaluated = (
        SELECT COUNT(*)
        FROM transactions
        WHERE transaction_status = 'Success'
    ),
    alerts_created = (
        SELECT COUNT(*)
        FROM fraud_indicators
        WHERE run_id = @run_id
    )
WHERE run_id = @run_id;

-- ============================================================
-- OUTPUT 1: DETECTION RUN SUMMARY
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
-- OUTPUT 2: FINDINGS BY RULE AND SEVERITY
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
-- OUTPUT 3: EVIDENCE WITH TRANSACTION DETAILS
-- ============================================================

SELECT
    fi.indicator_id,
    fi.rule_code,
    fi.indicator_type,
    fi.severity,
    t.transaction_reference,
    t.sender_account_id,
    t.receiver_account_id,
    c.currency_code,
    t.amount,
    t.transaction_time,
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
-- OUTPUT 4: ACCOUNT INVOLVEMENT SUMMARY
-- Counts an account whether it appeared as sender or receiver.
-- ============================================================

SELECT
    account_id,
    COUNT(DISTINCT transaction_id) AS flagged_transactions,
    COUNT(*) AS indicator_count,
    SUM(severity = 'HIGH') AS high_severity_indicators,
    SUM(severity = 'CRITICAL') AS critical_severity_indicators
FROM (
    SELECT
        fi.transaction_id,
        fi.severity,
        t.sender_account_id AS account_id
    FROM fraud_indicators AS fi
    JOIN transactions AS t
      ON t.transaction_id = fi.transaction_id
    WHERE fi.run_id = @run_id
      AND t.sender_account_id IS NOT NULL

    UNION ALL

    SELECT
        fi.transaction_id,
        fi.severity,
        t.receiver_account_id AS account_id
    FROM fraud_indicators AS fi
    JOIN transactions AS t
      ON t.transaction_id = fi.transaction_id
    WHERE fi.run_id = @run_id
      AND t.receiver_account_id IS NOT NULL
) AS account_signals
GROUP BY account_id
ORDER BY
    critical_severity_indicators DESC,
    high_severity_indicators DESC,
    indicator_count DESC;

-- End of File 15.
