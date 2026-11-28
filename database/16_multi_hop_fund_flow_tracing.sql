-- ============================================================================
-- SECURETRANSACT 2.0
-- FILE 16: MULTI-HOP FUND FLOW TRACING
-- Database: MySQL 8.0.16+
--
-- PURPOSE
-- Trace successful transfers from a selected root account through successive
-- receiving accounts. The output helps investigators identify possible
-- layering and pass-through activity.
--
-- IMPORTANT
-- 1. This is an investigative signal, NOT proof of fraud.
-- 2. Uses the existing SecureTransact schema and synthetic/demo data.
-- 3. Run the schema and File 12 (fraud intelligence foundation) first.
-- 4. Set @root_account_id before running this script.
-- 5. Amounts are cumulative transfer volume, not proof that identical funds
--    travelled through every hop. This script does not change balances.
-- 6. Only paths in the same currency are followed; no FX conversion is done.
-- ============================================================================

USE secure_transact_db;

-- ---------------------------------------------------------------------------
-- CONFIGURATION
-- ---------------------------------------------------------------------------
SET @root_account_id = 1;       -- Change this to the account to investigate.
SET @lookback_days = 30;        -- Lookback window for the first transfer.
SET @max_hops = 5;              -- Maximum number of transfer edges to follow.
SET @max_gap_hours = 72;        -- Maximum gap between consecutive transfers.

-- Preserve and increase GROUP_CONCAT capacity so path evidence is less likely
-- to be truncated when several valid paths are found.
SET @previous_group_concat_max_len = @@SESSION.group_concat_max_len;
SET SESSION group_concat_max_len = 65535;

-- ---------------------------------------------------------------------------
-- CONFIGURATION / ROOT ACCOUNT CHECKS
-- ---------------------------------------------------------------------------
SELECT
    @root_account_id AS configured_root_account_id,
    EXISTS (
        SELECT 1
        FROM accounts
        WHERE account_id = @root_account_id
    ) AS root_account_exists,
    @lookback_days AS lookback_days,
    @max_hops AS maximum_hops,
    @max_gap_hours AS maximum_gap_hours;

-- Create a detection-run record.
INSERT INTO fraud_detection_runs
(
    rule_set_version,
    run_status,
    started_at
)
VALUES
(
    'MULTI_HOP_TRACE_V1.1',
    'RUNNING',
    CURRENT_TIMESTAMP(6)
);

SET @run_id = LAST_INSERT_ID();

-- ---------------------------------------------------------------------------
-- TEMPORARY RESULT TABLE
-- One row represents one distinct path from the configured root account.
-- ---------------------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS tmp_multi_hop_fund_paths;

CREATE TEMPORARY TABLE tmp_multi_hop_fund_paths
(
    root_account_id INT NOT NULL,
    current_account_id INT NOT NULL,
    hop_count INT NOT NULL,
    first_transaction_time DATETIME(6) NOT NULL,
    last_transaction_time DATETIME(6) NOT NULL,
    last_transaction_id INT NOT NULL,
    cumulative_transfer_volume DECIMAL(20,2) NOT NULL,
    currency_id INT NOT NULL,
    account_path VARCHAR(2000) NOT NULL,
    transaction_path VARCHAR(2000) NOT NULL,
    INDEX idx_tmp_path_root_hops (root_account_id, hop_count),
    INDEX idx_tmp_path_current_account (current_account_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------------
-- TRACE SUCCESSFUL TRANSFERS USING A RECURSIVE CTE
-- Each transfer is an edge: sender_account_id -> receiver_account_id.
-- The next transfer must leave the account that received the previous one.
-- A repeated account is blocked to prevent circular paths.
-- ---------------------------------------------------------------------------
INSERT INTO tmp_multi_hop_fund_paths
(
    root_account_id,
    current_account_id,
    hop_count,
    first_transaction_time,
    last_transaction_time,
    last_transaction_id,
    cumulative_transfer_volume,
    currency_id,
    account_path,
    transaction_path
)
WITH RECURSIVE fund_paths AS
(
    -- Anchor: first successful transfer leaving the selected root account.
    SELECT
        t.sender_account_id AS root_account_id,
        t.receiver_account_id AS current_account_id,
        1 AS hop_count,
        CAST(t.transaction_time AS DATETIME(6)) AS first_transaction_time,
        CAST(t.transaction_time AS DATETIME(6)) AS last_transaction_time,
        t.transaction_id AS last_transaction_id,
        CAST(t.amount AS DECIMAL(20,2)) AS cumulative_transfer_volume,
        t.currency_id,
        CAST(
            CONCAT(t.sender_account_id, ',', t.receiver_account_id, ',')
            AS CHAR(2000)
        ) AS account_path,
        CAST(t.transaction_id AS CHAR(2000)) AS transaction_path
    FROM transactions t
    WHERE t.sender_account_id = @root_account_id
      AND t.receiver_account_id IS NOT NULL
      AND t.receiver_account_id <> t.sender_account_id
      AND t.transaction_status = 'Success'
      AND t.transaction_time >= DATE_SUB(
            CURRENT_TIMESTAMP(6), INTERVAL @lookback_days DAY
          )

    UNION ALL

    -- Recursive member: continue from the previous receiver account.
    SELECT
        fp.root_account_id,
        next_tx.receiver_account_id AS current_account_id,
        fp.hop_count + 1 AS hop_count,
        fp.first_transaction_time,
        CAST(next_tx.transaction_time AS DATETIME(6)) AS last_transaction_time,
        next_tx.transaction_id AS last_transaction_id,
        CAST(
            fp.cumulative_transfer_volume + next_tx.amount
            AS DECIMAL(20,2)
        ) AS cumulative_transfer_volume,
        fp.currency_id,
        CONCAT(fp.account_path, next_tx.receiver_account_id, ',') AS account_path,
        CONCAT(fp.transaction_path, ',', next_tx.transaction_id) AS transaction_path
    FROM fund_paths fp
    INNER JOIN transactions next_tx
        ON next_tx.sender_account_id = fp.current_account_id
       AND next_tx.currency_id = fp.currency_id
       AND next_tx.transaction_status = 'Success'
       AND next_tx.receiver_account_id IS NOT NULL
       AND next_tx.receiver_account_id <> next_tx.sender_account_id
       AND next_tx.transaction_time >= fp.last_transaction_time
       AND next_tx.transaction_time <= DATE_ADD(
            fp.last_transaction_time, INTERVAL @max_gap_hours HOUR
       )
       -- If timestamps are identical, use transaction_id as a stable
       -- tie-breaker so the same-time sequence is deterministic.
       AND (
            next_tx.transaction_time > fp.last_transaction_time
            OR next_tx.transaction_id > fp.last_transaction_id
       )
    WHERE fp.hop_count < @max_hops
      AND LOCATE(
            CONCAT(',', next_tx.receiver_account_id, ','),
            fp.account_path
          ) = 0
)
SELECT
    root_account_id,
    current_account_id,
    hop_count,
    first_transaction_time,
    last_transaction_time,
    last_transaction_id,
    cumulative_transfer_volume,
    currency_id,
    account_path,
    transaction_path
FROM fund_paths;

-- ---------------------------------------------------------------------------
-- CREATE INDICATORS FOR TRANSACTIONS IN QUALIFYING MULTI-HOP PATHS
-- A path must contain at least two transfers to qualify.
-- One indicator is created per transaction for this run and rule code.
-- ---------------------------------------------------------------------------
INSERT INTO fraud_indicators
(
    run_id,
    transaction_id,
    rule_code,
    indicator_type,
    severity,
    evidence,
    detected_at
)
SELECT
    @run_id,
    path_transactions.transaction_id,
    'MULTI_HOP_FUNDS_TRACE',
    'MULTI_HOP_FUND_MOVEMENT',
    CASE
        WHEN MAX(path_transactions.hop_count) >= 4 THEN 'CRITICAL'
        WHEN MAX(path_transactions.hop_count) = 3 THEN 'HIGH'
        ELSE 'MEDIUM'
    END,
    JSON_OBJECT(
        'root_account_id', @root_account_id,
        'max_hops_in_path', MAX(path_transactions.hop_count),
        'account_paths', GROUP_CONCAT(
            DISTINCT path_transactions.account_path SEPARATOR ' | '
        ),
        'transaction_paths', GROUP_CONCAT(
            DISTINCT path_transactions.transaction_path SEPARATOR ' | '
        ),
        'first_seen_transfer', MIN(path_transactions.first_transaction_time),
        'last_seen_transfer', MAX(path_transactions.last_transaction_time),
        'configured_max_gap_hours', @max_gap_hours,
        'amount_interpretation', 'Cumulative transfer volume; not traced balance'
    ),
    CURRENT_TIMESTAMP(6)
FROM
(
    SELECT
        fp.hop_count,
        fp.account_path,
        fp.transaction_path,
        fp.first_transaction_time,
        fp.last_transaction_time,
        CAST(tx_id.transaction_id AS UNSIGNED) AS transaction_id
    FROM tmp_multi_hop_fund_paths fp
    INNER JOIN JSON_TABLE(
        CONCAT('[', fp.transaction_path, ']'),
        '$[*]' COLUMNS (
            transaction_id INT PATH '$'
        )
    ) AS tx_id
    WHERE fp.hop_count >= 2
) AS path_transactions
GROUP BY path_transactions.transaction_id;

-- ---------------------------------------------------------------------------
-- COMPLETE THE DETECTION RUN
-- ---------------------------------------------------------------------------
UPDATE fraud_detection_runs
SET
    run_status = 'COMPLETED',
    completed_at = CURRENT_TIMESTAMP(6),
    transactions_evaluated =
    (
        SELECT COUNT(DISTINCT transaction_id)
        FROM transactions
        WHERE transaction_status = 'Success'
          AND transaction_time >= DATE_SUB(
                CURRENT_TIMESTAMP(6), INTERVAL @lookback_days DAY
              )
    ),
    alerts_created =
    (
        SELECT COUNT(*)
        FROM fraud_indicators
        WHERE run_id = @run_id
    )
WHERE run_id = @run_id;

-- Restore the caller's original session setting.
SET SESSION group_concat_max_len = @previous_group_concat_max_len;

-- ============================================================================
-- OUTPUT 1: DETECTION RUN SUMMARY
-- ============================================================================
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

-- ============================================================================
-- OUTPUT 2: ALL TRACED FUND PATHS
-- account_path and transaction_path preserve the sequence of each path.
-- ============================================================================
SELECT
    root_account_id,
    account_path,
    transaction_path,
    hop_count,
    cumulative_transfer_volume,
    currency_id,
    first_transaction_time,
    last_transaction_time
FROM tmp_multi_hop_fund_paths
WHERE hop_count >= 2
ORDER BY hop_count DESC, last_transaction_time DESC;

-- ============================================================================
-- OUTPUT 3: TRANSACTION-LEVEL MULTI-HOP INDICATORS
-- ============================================================================
SELECT
    fi.indicator_id,
    fi.transaction_id,
    fi.rule_code,
    fi.severity,
    fi.evidence,
    fi.detected_at
FROM fraud_indicators fi
WHERE fi.run_id = @run_id
ORDER BY
    FIELD(fi.severity, 'CRITICAL', 'HIGH', 'MEDIUM', 'LOW'),
    fi.transaction_id;

-- ============================================================================
-- OUTPUT 4: ALL ACCOUNTS APPEARING IN QUALIFYING PATHS
-- This includes intermediate accounts, not just path endpoints.
-- ============================================================================
SELECT
    a.account_id,
    COUNT(*) AS path_appearances
FROM accounts a
INNER JOIN tmp_multi_hop_fund_paths fp
    ON FIND_IN_SET(
        CAST(a.account_id AS CHAR),
        fp.account_path
    ) > 0
WHERE fp.hop_count >= 2
GROUP BY a.account_id
ORDER BY path_appearances DESC, a.account_id;

-- Temporary results remain available for review in this Workbench session.
-- Uncomment the following line when you no longer need them:
-- DROP TEMPORARY TABLE IF EXISTS tmp_multi_hop_fund_paths;
