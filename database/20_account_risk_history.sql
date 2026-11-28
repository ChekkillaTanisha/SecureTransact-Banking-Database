
/*
  SECURETRANSACT 2.0
  FILE 20: ACCOUNT-LEVEL FRAUD INTELLIGENCE & RISK PROFILING
  MySQL 8.0.16+

  PURPOSE:
  Aggregate transaction-level risk into account-level risk profiles.

  FEATURES:
  - Latest transaction risk assessment
  - Sender and receiver account exposure
  - Fraud indicator aggregation
  - Account-level risk scoring
  - Historical risk snapshots
  - Account risk reports

  IMPORTANT:
  - Uses existing account_risk_history from File 12.
  - Preserves previous risk history.
  - Does not combine transaction amounts across currencies.
  - Risk scores are investigative signals, not proof of fraud.
*/

USE secure_transact_db;

-- ============================================================
-- 1. CONFIGURATION
-- ============================================================

SET @account_risk_lookback_days = 30;
SET @account_risk_version = 'ACCOUNT_RISK_V1.0';

-- ============================================================
-- 2. START DETECTION RUN
-- ============================================================

INSERT INTO fraud_detection_runs
    (rule_set_version, run_status, started_at)
VALUES
    (@account_risk_version, 'RUNNING', CURRENT_TIMESTAMP(6));

SET @account_risk_run_id = LAST_INSERT_ID();

-- ============================================================
-- 3. GET LATEST RISK ASSESSMENT PER TRANSACTION
-- ============================================================

DROP TEMPORARY TABLE IF EXISTS tmp_latest_tx_risk;

CREATE TEMPORARY TABLE tmp_latest_tx_risk
(
    transaction_id INT NOT NULL PRIMARY KEY,
    risk_score DECIMAL(5,2) NOT NULL,
    risk_level VARCHAR(10) NOT NULL,
    assessed_at DATETIME(6) NOT NULL
) ENGINE=InnoDB;

INSERT INTO tmp_latest_tx_risk
(
    transaction_id,
    risk_score,
    risk_level,
    assessed_at
)
SELECT
    ranked.transaction_id,
    ranked.risk_score,
    ranked.risk_level,
    ranked.assessed_at
FROM
(
    SELECT
        tra.transaction_id,
        tra.risk_score,
        tra.risk_level,
        tra.assessed_at,
        ROW_NUMBER() OVER
        (
            PARTITION BY tra.transaction_id
            ORDER BY tra.assessed_at DESC, tra.assessment_id DESC
        ) AS rn
    FROM transaction_risk_assessments tra
    WHERE tra.assessed_at >=
          CURRENT_TIMESTAMP(6) - INTERVAL @account_risk_lookback_days DAY
      AND tra.assessed_at <= CURRENT_TIMESTAMP(6)
) ranked
WHERE ranked.rn = 1;

-- ============================================================
-- 4. CREATE SEPARATE COPIES FOR SENDER AND RECEIVER
-- FIX FOR MYSQL ERROR 1137: CAN'T REOPEN TEMPORARY TABLE
-- ============================================================

DROP TEMPORARY TABLE IF EXISTS tmp_latest_tx_sender;
DROP TEMPORARY TABLE IF EXISTS tmp_latest_tx_receiver;

CREATE TEMPORARY TABLE tmp_latest_tx_sender
(
    transaction_id INT NOT NULL PRIMARY KEY,
    risk_score DECIMAL(5,2) NOT NULL,
    risk_level VARCHAR(10) NOT NULL,
    assessed_at DATETIME(6) NOT NULL
) ENGINE=InnoDB;

CREATE TEMPORARY TABLE tmp_latest_tx_receiver
(
    transaction_id INT NOT NULL PRIMARY KEY,
    risk_score DECIMAL(5,2) NOT NULL,
    risk_level VARCHAR(10) NOT NULL,
    assessed_at DATETIME(6) NOT NULL
) ENGINE=InnoDB;

INSERT INTO tmp_latest_tx_sender
SELECT * FROM tmp_latest_tx_risk;

INSERT INTO tmp_latest_tx_receiver
SELECT * FROM tmp_latest_tx_risk;

-- ============================================================
-- 5. CALCULATE ACCOUNT TRANSACTION EXPOSURE
-- ============================================================

DROP TEMPORARY TABLE IF EXISTS tmp_account_tx_exposure;

CREATE TEMPORARY TABLE tmp_account_tx_exposure
(
    account_id INT NOT NULL PRIMARY KEY,
    assessed_transaction_count INT NOT NULL,
    average_transaction_risk DECIMAL(7,2) NOT NULL,
    maximum_transaction_risk DECIMAL(5,2) NOT NULL,
    high_or_critical_transaction_count INT NOT NULL
) ENGINE=InnoDB;

INSERT INTO tmp_account_tx_exposure
(
    account_id,
    assessed_transaction_count,
    average_transaction_risk,
    maximum_transaction_risk,
    high_or_critical_transaction_count
)
SELECT
    exposure.account_id,
    COUNT(*) AS assessed_transaction_count,
    AVG(exposure.risk_score),
    MAX(exposure.risk_score),
    SUM(
        CASE
            WHEN exposure.risk_level IN ('HIGH','CRITICAL')
            THEN 1 ELSE 0
        END
    )
FROM
(
    -- Sender exposure
    SELECT
        t.sender_account_id AS account_id,
        t.transaction_id,
        sender_risk.risk_score,
        sender_risk.risk_level
    FROM transactions t
    JOIN tmp_latest_tx_sender sender_risk
      ON sender_risk.transaction_id = t.transaction_id
    WHERE t.sender_account_id IS NOT NULL

    UNION ALL

    -- Receiver exposure
    SELECT
        t.receiver_account_id AS account_id,
        t.transaction_id,
        receiver_risk.risk_score,
        receiver_risk.risk_level
    FROM transactions t
    JOIN tmp_latest_tx_receiver receiver_risk
      ON receiver_risk.transaction_id = t.transaction_id
    WHERE t.receiver_account_id IS NOT NULL
      AND (
          t.sender_account_id IS NULL
          OR t.receiver_account_id <> t.sender_account_id
      )
) exposure
GROUP BY exposure.account_id;

-- ============================================================
-- 6. AGGREGATE FRAUD INDICATORS BY ACCOUNT
-- ============================================================

DROP TEMPORARY TABLE IF EXISTS tmp_account_indicator_exposure;

CREATE TEMPORARY TABLE tmp_account_indicator_exposure
(
    account_id INT NOT NULL PRIMARY KEY,
    indicator_count INT NOT NULL,
    distinct_rule_count INT NOT NULL,
    critical_indicator_count INT NOT NULL,
    high_indicator_count INT NOT NULL,
    medium_indicator_count INT NOT NULL,
    low_indicator_count INT NOT NULL
) ENGINE=InnoDB;

INSERT INTO tmp_account_indicator_exposure
(
    account_id,
    indicator_count,
    distinct_rule_count,
    critical_indicator_count,
    high_indicator_count,
    medium_indicator_count,
    low_indicator_count
)
SELECT
    signals.account_id,
    COUNT(*),
    COUNT(DISTINCT signals.rule_code),
    SUM(signals.severity = 'CRITICAL'),
    SUM(signals.severity = 'HIGH'),
    SUM(signals.severity = 'MEDIUM'),
    SUM(signals.severity = 'LOW')
FROM
(
    -- Sender indicators
    SELECT
        t.sender_account_id AS account_id,
        fi.indicator_id,
        fi.rule_code,
        fi.severity
    FROM fraud_indicators fi
    JOIN transactions t
      ON t.transaction_id = fi.transaction_id
    WHERE fi.detected_at >=
          CURRENT_TIMESTAMP(6) - INTERVAL @account_risk_lookback_days DAY
      AND fi.detected_at <= CURRENT_TIMESTAMP(6)
      AND t.sender_account_id IS NOT NULL

    UNION ALL

    -- Receiver indicators
    SELECT
        t.receiver_account_id AS account_id,
        fi.indicator_id,
        fi.rule_code,
        fi.severity
    FROM fraud_indicators fi
    JOIN transactions t
      ON t.transaction_id = fi.transaction_id
    WHERE fi.detected_at >=
          CURRENT_TIMESTAMP(6) - INTERVAL @account_risk_lookback_days DAY
      AND fi.detected_at <= CURRENT_TIMESTAMP(6)
      AND t.receiver_account_id IS NOT NULL
      AND (
          t.sender_account_id IS NULL
          OR t.receiver_account_id <> t.sender_account_id
      )
) signals
GROUP BY signals.account_id;

-- ============================================================
-- 7. BUILD ACCOUNT-LEVEL RISK PROFILES
-- ============================================================

DROP TEMPORARY TABLE IF EXISTS tmp_account_risk_profile;

CREATE TEMPORARY TABLE tmp_account_risk_profile
(
    account_id INT NOT NULL PRIMARY KEY,
    assessed_transaction_count INT NOT NULL,
    average_transaction_risk DECIMAL(7,2) NOT NULL,
    maximum_transaction_risk DECIMAL(5,2) NOT NULL,
    high_or_critical_transaction_count INT NOT NULL,
    indicator_count INT NOT NULL,
    distinct_rule_count INT NOT NULL,
    critical_indicator_count INT NOT NULL,
    high_indicator_count INT NOT NULL,
    medium_indicator_count INT NOT NULL,
    low_indicator_count INT NOT NULL,
    account_risk_score DECIMAL(5,2) NOT NULL,
    account_risk_level VARCHAR(10) NOT NULL
) ENGINE=InnoDB;

INSERT INTO tmp_account_risk_profile
SELECT
    a.account_id,

    COALESCE(tx.assessed_transaction_count, 0),
    COALESCE(tx.average_transaction_risk, 0),
    COALESCE(tx.maximum_transaction_risk, 0),
    COALESCE(tx.high_or_critical_transaction_count, 0),

    COALESCE(ind.indicator_count, 0),
    COALESCE(ind.distinct_rule_count, 0),
    COALESCE(ind.critical_indicator_count, 0),
    COALESCE(ind.high_indicator_count, 0),
    COALESCE(ind.medium_indicator_count, 0),
    COALESCE(ind.low_indicator_count, 0),

    LEAST(
        100,
        ROUND(
              COALESCE(tx.maximum_transaction_risk, 0) * 0.40
            + COALESCE(tx.average_transaction_risk, 0) * 0.20
            + LEAST(COALESCE(ind.distinct_rule_count, 0) * 5, 20)
            + LEAST(COALESCE(ind.critical_indicator_count, 0) * 10, 20)
            + LEAST(COALESCE(ind.high_indicator_count, 0) * 5, 15)
            + LEAST(COALESCE(tx.high_or_critical_transaction_count, 0) * 2, 10),
            2
        )
    ),

    CASE
        WHEN
            COALESCE(tx.maximum_transaction_risk, 0) * 0.40
            + COALESCE(tx.average_transaction_risk, 0) * 0.20
            + LEAST(COALESCE(ind.distinct_rule_count, 0) * 5, 20)
            + LEAST(COALESCE(ind.critical_indicator_count, 0) * 10, 20)
            + LEAST(COALESCE(ind.high_indicator_count, 0) * 5, 15)
            + LEAST(COALESCE(ind.high_indicator_count, 0) * 0, 0)
            + LEAST(COALESCE(tx.high_or_critical_transaction_count, 0) * 2, 10)
            >= 80 THEN 'CRITICAL'

        WHEN
            COALESCE(tx.maximum_transaction_risk, 0) * 0.40
            + COALESCE(tx.average_transaction_risk, 0) * 0.20
            + LEAST(COALESCE(ind.distinct_rule_count, 0) * 5, 20)
            + LEAST(COALESCE(ind.critical_indicator_count, 0) * 10, 20)
            + LEAST(COALESCE(ind.high_indicator_count, 0) * 5, 15)
            + LEAST(COALESCE(tx.high_or_critical_transaction_count, 0) * 2, 10)
            >= 60 THEN 'HIGH'

        WHEN
            COALESCE(tx.maximum_transaction_risk, 0) * 0.40
            + COALESCE(tx.average_transaction_risk, 0) * 0.20
            + LEAST(COALESCE(ind.distinct_rule_count, 0) * 5, 20)
            + LEAST(COALESCE(ind.critical_indicator_count, 0) * 10, 20)
            + LEAST(COALESCE(ind.high_indicator_count, 0) * 5, 15)
            + LEAST(COALESCE(tx.high_or_critical_transaction_count, 0) * 2, 10)
            >= 30 THEN 'MEDIUM'

        ELSE 'LOW'
    END

FROM accounts a
LEFT JOIN tmp_account_tx_exposure tx
    ON tx.account_id = a.account_id
LEFT JOIN tmp_account_indicator_exposure ind
    ON ind.account_id = a.account_id;

-- ============================================================
-- 8. SAVE ACCOUNT RISK HISTORY
-- ============================================================

INSERT INTO account_risk_history
(
    run_id,
    account_id,
    risk_score,
    risk_level,
    risk_reasons,
    assessed_at
)
SELECT
    @account_risk_run_id,
    p.account_id,
    p.account_risk_score,
    p.account_risk_level,

    JSON_OBJECT(
        'profiling_version', @account_risk_version,
        'lookback_days', @account_risk_lookback_days,
        'assessed_transaction_count', p.assessed_transaction_count,
        'average_transaction_risk', p.average_transaction_risk,
        'maximum_transaction_risk', p.maximum_transaction_risk,
        'high_or_critical_transaction_count',
            p.high_or_critical_transaction_count,
        'indicator_count', p.indicator_count,
        'distinct_rule_count', p.distinct_rule_count,
        'critical_indicator_count', p.critical_indicator_count,
        'high_indicator_count', p.high_indicator_count,
        'medium_indicator_count', p.medium_indicator_count,
        'low_indicator_count', p.low_indicator_count
    ),
    CURRENT_TIMESTAMP(6)
FROM tmp_account_risk_profile p;

-- ============================================================
-- 9. COMPLETE DETECTION RUN
-- ============================================================

UPDATE fraud_detection_runs
SET
    run_status = 'COMPLETED',
    completed_at = CURRENT_TIMESTAMP(6),
    transactions_evaluated = (
        SELECT COUNT(*) FROM tmp_latest_tx_risk
    ),
    alerts_created = (
        SELECT COUNT(*)
        FROM tmp_account_risk_profile
        WHERE account_risk_score >= 30
    )
WHERE run_id = @account_risk_run_id;

-- ============================================================
-- 10. OUTPUT: ACCOUNT RISK PROFILE
-- ============================================================

SELECT
    arp.account_id,
    a.account_number,
    c.customer_code,
    CONCAT(c.first_name, ' ', c.last_name) AS customer_name,
    a.account_status,
    arp.account_risk_score,
    arp.account_risk_level,
    arp.assessed_transaction_count,
    arp.average_transaction_risk,
    arp.maximum_transaction_risk,
    arp.high_or_critical_transaction_count,
    arp.indicator_count,
    arp.distinct_rule_count,
    arp.critical_indicator_count,
    arp.high_indicator_count,
    arp.medium_indicator_count,
    arp.low_indicator_count
FROM tmp_account_risk_profile arp
JOIN accounts a
    ON a.account_id = arp.account_id
JOIN customers c
    ON c.customer_id = a.customer_id
ORDER BY
    arp.account_risk_score DESC,
    arp.indicator_count DESC,
    arp.account_id;

-- ============================================================
-- 11. ACCOUNT RISK HISTORY FOR THIS RUN
-- ============================================================

SELECT
    arh.run_id,
    arh.account_id,
    a.account_number,
    CONCAT(c.first_name, ' ', c.last_name) AS customer_name,
    arh.risk_score,
    arh.risk_level,
    arh.assessed_at,
    arh.risk_reasons
FROM account_risk_history arh
JOIN accounts a
    ON a.account_id = arh.account_id
JOIN customers c
    ON c.customer_id = a.customer_id
WHERE arh.run_id = @account_risk_run_id
ORDER BY arh.risk_score DESC;

-- ============================================================
-- 12. VALIDATION SUMMARY
-- ============================================================

SELECT
    @account_risk_run_id AS run_id,
    (SELECT COUNT(*) FROM accounts) AS total_accounts,
    (SELECT COUNT(*)
     FROM account_risk_history
     WHERE run_id = @account_risk_run_id) AS snapshots_created,
    (SELECT COUNT(*)
     FROM account_risk_history
     WHERE run_id = @account_risk_run_id
       AND risk_level IN ('HIGH', 'CRITICAL')) AS high_priority_accounts;

-- ============================================================
-- 13. CLEAN UP TEMPORARY TABLES
-- ============================================================

DROP TEMPORARY TABLE IF EXISTS tmp_latest_tx_sender;
DROP TEMPORARY TABLE IF EXISTS tmp_latest_tx_receiver;
DROP TEMPORARY TABLE IF EXISTS tmp_latest_tx_risk;
DROP TEMPORARY TABLE IF EXISTS tmp_account_tx_exposure;
DROP TEMPORARY TABLE IF EXISTS tmp_account_indicator_exposure;
DROP TEMPORARY TABLE IF EXISTS tmp_account_risk_profile;

-- ============================================================
-- END OF FILE 20
-- ============================================================
