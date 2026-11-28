/*
  SECURETRANSACT - FRAUD INTELLIGENCE FOUNDATION
  Target: MySQL 8.0.16+

  PURPOSE
  Add an investigation and fraud-detection layer to the existing
  secure_transact_db schema WITHOUT dropping or replacing existing tables.

  RUN AFTER the existing files 01-08 have been executed successfully.
  This is an additive foundation; it does not claim to detect fraud by itself.

  IMPORTANT
  - Run this file once on the existing project database.
  - Back up the database before applying schema changes.
  - Use synthetic data only; never insert real PAN, Aadhaar, passwords,
    OTPs, card numbers, or other sensitive authentication data.
*/

USE secure_transact_db;

-- ============================================================
-- 1. TRANSACTION CONTEXT
-- One optional context record per transaction. Stores signals needed
-- for behavioural analysis without overloading the core transaction row.
-- ============================================================

CREATE TABLE IF NOT EXISTS transaction_context (
    transaction_id INT NOT NULL,
    channel ENUM('UPI_APP','MOBILE_BANKING','INTERNET_BANKING',
                 'ATM','POS','BRANCH','API','SWIFT_PORTAL','OTHER') NOT NULL,
    device_fingerprint VARCHAR(128),
    ip_address VARCHAR(45),
    origin_country_code CHAR(2),
    recipient_bank_name VARCHAR(120),
    merchant_category_code CHAR(4),
    session_reference VARCHAR(100),
    beneficiary_id INT,
    context_recorded_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (transaction_id),
    CONSTRAINT fk_tx_context_transaction
        FOREIGN KEY (transaction_id) REFERENCES transactions(transaction_id),
    CONSTRAINT fk_tx_context_beneficiary
        FOREIGN KEY (beneficiary_id) REFERENCES beneficiaries(beneficiary_id),
    INDEX idx_tx_context_device (device_fingerprint),
    INDEX idx_tx_context_ip (ip_address),
    INDEX idx_tx_context_country (origin_country_code),
    INDEX idx_tx_context_beneficiary (beneficiary_id)
) ENGINE=InnoDB;

-- ============================================================
-- 2. DETECTION RUNS
-- Every execution of the fraud rules gets a run ID. This makes results
-- reproducible and lets us compare rule-set versions over time.
-- ============================================================

CREATE TABLE IF NOT EXISTS fraud_detection_runs (
    run_id BIGINT AUTO_INCREMENT PRIMARY KEY,
    rule_set_version VARCHAR(30) NOT NULL,
    run_status ENUM('RUNNING','COMPLETED','FAILED') NOT NULL DEFAULT 'RUNNING',
    started_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    completed_at DATETIME(6),
    transactions_evaluated INT UNSIGNED NOT NULL DEFAULT 0,
    alerts_created INT UNSIGNED NOT NULL DEFAULT 0,
    error_message VARCHAR(1000),
    CONSTRAINT chk_detection_run_times
        CHECK (completed_at IS NULL OR completed_at >= started_at),
    INDEX idx_detection_runs_started (started_at),
    INDEX idx_detection_runs_status (run_status)
) ENGINE=InnoDB;

-- ============================================================
-- 3. FRAUD INDICATORS
-- A row represents one rule finding for one transaction in one run.
-- Evidence is structured JSON, not an unsearchable remarks string.
-- ============================================================

CREATE TABLE IF NOT EXISTS fraud_indicators (
    indicator_id BIGINT AUTO_INCREMENT PRIMARY KEY,
    run_id BIGINT NOT NULL,
    transaction_id INT NOT NULL,
    rule_code VARCHAR(50) NOT NULL,
    indicator_type VARCHAR(100) NOT NULL,
    severity ENUM('LOW','MEDIUM','HIGH','CRITICAL') NOT NULL,
    evidence JSON NOT NULL,
    detected_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    review_status ENUM('NEW','ACKNOWLEDGED','FALSE_POSITIVE','CONFIRMED')
        NOT NULL DEFAULT 'NEW',
    CONSTRAINT fk_indicator_run
        FOREIGN KEY (run_id) REFERENCES fraud_detection_runs(run_id),
    CONSTRAINT fk_indicator_transaction
        FOREIGN KEY (transaction_id) REFERENCES transactions(transaction_id),
    UNIQUE KEY uq_indicator_run_transaction_rule
        (run_id, transaction_id, rule_code),
    INDEX idx_indicator_transaction_time (transaction_id, detected_at),
    INDEX idx_indicator_severity_status (severity, review_status),
    INDEX idx_indicator_rule_time (rule_code, detected_at)
) ENGINE=InnoDB;

-- ============================================================
-- 4. TRANSACTION RISK ASSESSMENTS
-- Keep every assessment so score changes can be audited. Scores are
-- normalized to 0-100; they are prioritization signals, not proof of fraud.
-- ============================================================

CREATE TABLE IF NOT EXISTS transaction_risk_assessments (
    assessment_id BIGINT AUTO_INCREMENT PRIMARY KEY,
    run_id BIGINT NOT NULL,
    transaction_id INT NOT NULL,
    risk_score DECIMAL(5,2) NOT NULL,
    risk_level ENUM('LOW','MEDIUM','HIGH','CRITICAL') NOT NULL,
    scoring_version VARCHAR(30) NOT NULL,
    assessed_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    score_explanation JSON,
    CONSTRAINT chk_transaction_risk_score
        CHECK (risk_score >= 0 AND risk_score <= 100),
    CONSTRAINT fk_tx_risk_run
        FOREIGN KEY (run_id) REFERENCES fraud_detection_runs(run_id),
    CONSTRAINT fk_tx_risk_transaction
        FOREIGN KEY (transaction_id) REFERENCES transactions(transaction_id),
    UNIQUE KEY uq_tx_risk_run (run_id, transaction_id),
    INDEX idx_tx_risk_priority (risk_level, risk_score, assessed_at),
    INDEX idx_tx_risk_transaction (transaction_id, assessed_at)
) ENGINE=InnoDB;

-- ============================================================
-- 5. ACCOUNT RISK HISTORY
-- Historical snapshots support account-level behaviour and mule-account
-- monitoring without overwriting yesterday's risk assessment.
-- ============================================================

CREATE TABLE IF NOT EXISTS account_risk_history (
    account_risk_id BIGINT AUTO_INCREMENT PRIMARY KEY,
    run_id BIGINT NOT NULL,
    account_id INT NOT NULL,
    risk_score DECIMAL(5,2) NOT NULL,
    risk_level ENUM('LOW','MEDIUM','HIGH','CRITICAL') NOT NULL,
    risk_reasons JSON NOT NULL,
    assessed_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT chk_account_risk_score
        CHECK (risk_score >= 0 AND risk_score <= 100),
    CONSTRAINT fk_account_risk_run
        FOREIGN KEY (run_id) REFERENCES fraud_detection_runs(run_id),
    CONSTRAINT fk_account_risk_account
        FOREIGN KEY (account_id) REFERENCES accounts(account_id),
    UNIQUE KEY uq_account_risk_run (run_id, account_id),
    INDEX idx_account_risk_priority (risk_level, risk_score, assessed_at),
    INDEX idx_account_risk_account_time (account_id, assessed_at)
) ENGINE=InnoDB;

-- ============================================================
-- 6. FRAUD CASES
-- An investigation case can group multiple transactions and accounts.
-- This is essential for connected-account / mule-network investigations.
-- ============================================================

CREATE TABLE IF NOT EXISTS fraud_cases (
    case_id BIGINT AUTO_INCREMENT PRIMARY KEY,
    case_reference VARCHAR(30) NOT NULL,
    case_type ENUM('APP_SCAM','MULE_NETWORK','ACCOUNT_TAKEOVER',
                   'CARD_FRAUD','SUSPICIOUS_TRANSFER','OTHER') NOT NULL,
    priority ENUM('LOW','MEDIUM','HIGH','CRITICAL') NOT NULL DEFAULT 'MEDIUM',
    case_status ENUM('OPEN','UNDER_REVIEW','ESCALATED','CLOSED','DISMISSED')
        NOT NULL DEFAULT 'OPEN',
    case_summary VARCHAR(500) NOT NULL,
    assigned_employee_id INT,
    opened_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    closed_at DATETIME(6),
    CONSTRAINT uq_fraud_case_reference UNIQUE (case_reference),
    CONSTRAINT fk_fraud_case_employee
        FOREIGN KEY (assigned_employee_id) REFERENCES employees(employee_id),
    CONSTRAINT chk_fraud_case_dates
        CHECK (closed_at IS NULL OR closed_at >= opened_at),
    INDEX idx_fraud_case_queue (case_status, priority, opened_at),
    INDEX idx_fraud_case_assignee (assigned_employee_id, case_status)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS fraud_case_accounts (
    case_id BIGINT NOT NULL,
    account_id INT NOT NULL,
    involvement_role ENUM('VICTIM','SUSPECT','MULE','BENEFICIARY',
                          'COUNTERPARTY','UNKNOWN') NOT NULL DEFAULT 'UNKNOWN',
    linked_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (case_id, account_id),
    CONSTRAINT fk_case_account_case
        FOREIGN KEY (case_id) REFERENCES fraud_cases(case_id),
    CONSTRAINT fk_case_account_account
        FOREIGN KEY (account_id) REFERENCES accounts(account_id),
    INDEX idx_case_accounts_account (account_id, involvement_role)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS fraud_case_transactions (
    case_id BIGINT NOT NULL,
    transaction_id INT NOT NULL,
    relevance_note VARCHAR(500),
    linked_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (case_id, transaction_id),
    CONSTRAINT fk_case_tx_case
        FOREIGN KEY (case_id) REFERENCES fraud_cases(case_id),
    CONSTRAINT fk_case_tx_transaction
        FOREIGN KEY (transaction_id) REFERENCES transactions(transaction_id),
    INDEX idx_case_transactions_transaction (transaction_id)
) ENGINE=InnoDB;

-- ============================================================
-- 7. CUSTOMER FRAUD REPORTS
-- Supports victim-reported APP scams and other incidents. A report is
-- not automatically proof that the linked transaction is fraudulent.
-- ============================================================

CREATE TABLE IF NOT EXISTS fraud_reports (
    report_id BIGINT AUTO_INCREMENT PRIMARY KEY,
    case_id BIGINT NOT NULL,
    customer_id INT NOT NULL,
    scam_type ENUM('APP_SCAM','PHISHING','VISHING','SMISHING',
                   'IMPERSONATION','INVESTMENT_SCAM','OTHER') NOT NULL,
    reported_loss DECIMAL(18,2) NOT NULL,
    currency_id INT NOT NULL,
    incident_at DATETIME(6),
    reported_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    customer_statement TEXT,
    report_status ENUM('RECEIVED','VALIDATING','ACCEPTED','REJECTED','CLOSED')
        NOT NULL DEFAULT 'RECEIVED',
    CONSTRAINT chk_fraud_report_loss CHECK (reported_loss >= 0),
    CONSTRAINT fk_fraud_report_case
        FOREIGN KEY (case_id) REFERENCES fraud_cases(case_id),
    CONSTRAINT fk_fraud_report_customer
        FOREIGN KEY (customer_id) REFERENCES customers(customer_id),
    CONSTRAINT fk_fraud_report_currency
        FOREIGN KEY (currency_id) REFERENCES currencies(currency_id),
    INDEX idx_fraud_reports_customer_time (customer_id, reported_at),
    INDEX idx_fraud_reports_status (report_status, reported_at)
) ENGINE=InnoDB;

-- ============================================================
-- 8. TRANSACTION STATUS HISTORY
-- transactions.updated_at only tells us the latest update time.
-- This table preserves each status transition for audit and analysis.
-- ============================================================

CREATE TABLE IF NOT EXISTS transaction_status_history (
    status_history_id BIGINT AUTO_INCREMENT PRIMARY KEY,
    transaction_id INT NOT NULL,
    old_status ENUM('Pending','Success','Failed','Cancelled'),
    new_status ENUM('Pending','Success','Failed','Cancelled') NOT NULL,
    changed_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    changed_by_employee_id INT,
    change_reason VARCHAR(500),
    CONSTRAINT fk_tx_status_history_transaction
        FOREIGN KEY (transaction_id) REFERENCES transactions(transaction_id),
    CONSTRAINT fk_tx_status_history_employee
        FOREIGN KEY (changed_by_employee_id) REFERENCES employees(employee_id),
    INDEX idx_tx_status_history_transaction (transaction_id, changed_at),
    INDEX idx_tx_status_history_new_status (new_status, changed_at)
) ENGINE=InnoDB;

-- ============================================================
-- 9. OPERATIONAL VIEWS FOR INVESTIGATORS
-- ============================================================

CREATE OR REPLACE VIEW v_open_fraud_case_queue AS
SELECT
    fc.case_id,
    fc.case_reference,
    fc.case_type,
    fc.priority,
    fc.case_status,
    fc.case_summary,
    fc.opened_at,
    e.employee_id,
    CONCAT(e.first_name, ' ', e.last_name) AS assigned_employee
FROM fraud_cases AS fc
LEFT JOIN employees AS e
    ON e.employee_id = fc.assigned_employee_id
WHERE fc.case_status IN ('OPEN', 'UNDER_REVIEW', 'ESCALATED');

CREATE OR REPLACE VIEW v_latest_transaction_risk AS
SELECT
    tra.assessment_id,
    tra.transaction_id,
    t.transaction_reference,
    tra.risk_score,
    tra.risk_level,
    tra.scoring_version,
    tra.assessed_at
FROM transaction_risk_assessments AS tra
JOIN transactions AS t
    ON t.transaction_id = tra.transaction_id
JOIN (
    SELECT transaction_id, MAX(assessed_at) AS latest_assessed_at
    FROM transaction_risk_assessments
    GROUP BY transaction_id
) AS latest
    ON latest.transaction_id = tra.transaction_id
   AND latest.latest_assessed_at = tra.assessed_at;

-- ============================================================
-- 10. BASIC SCHEMA VALIDATION
-- Expected: the ten new tables and two views should now exist.
-- ============================================================

SHOW TABLES;
SHOW FULL TABLES WHERE Table_type = 'VIEW';
