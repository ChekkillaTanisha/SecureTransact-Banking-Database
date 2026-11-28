/*
  SECURETRANSACT 2.0 - FILE 13
  REALISTIC SYNTHETIC FRAUD SCENARIOS
  Target: MySQL 8.0.16+

  PREREQUISITES
  1. Existing SecureTransact database files 01-08 have run successfully.
  2. 12_fraud_intelligence_foundation.sql has run successfully.
  3. The original sample data exists (customers/accounts 1-10, employees 1-10).

  PURPOSE
  Add a small, deterministic, time-based dataset for testing fraud rules.
  These are fictional scenarios, not real customer records or real fraud cases.

  IMPORTANT
  - Run once. Transaction references and case references are unique.
  - The script adds historical ledger rows; it does not modify account balances.
  - All scenario transfers below use INR accounts 1, 2 and 5 to avoid
    introducing cross-currency transfers into this test dataset.
  - A flagged pattern is an investigation lead, not proof of wrongdoing.
*/

USE secure_transact_db;

-- ============================================================
-- SCENARIO 1: APP-SCAM REPORT
-- Customer/account 1 reports being manipulated into sending INR 18,000
-- to account 5. Account 5 forwards most of the funds to account 2 shortly
-- afterwards. This is a synthetic illustration of an authorized payment
-- followed by rapid onward movement.
-- ============================================================

INSERT INTO transactions
(transaction_reference, sender_account_id, receiver_account_id,
 transaction_type_id, currency_id, amount, transaction_status,
 remarks, transaction_time)
VALUES
('ST2_APP_0001', 1, 5, 3, 1, 18000.00, 'Success',
 'SYNTHETIC APP scam scenario - victim payment', '2026-11-20 10:00:00'),
('ST2_APP_0002', 5, 2, 4, 1, 17000.00, 'Success',
 'SYNTHETIC APP scam scenario - rapid onward transfer', '2026-11-20 10:09:00');

-- ============================================================
-- SCENARIO 2: MULTIPLE SOURCES -> COMMON RECEIVING ACCOUNT
-- Account 5 receives transfers from accounts 1 and 2 in a short period,
-- then sends a large portion onward. This creates a test pattern for
-- aggregation, velocity analysis and account-network investigation.
-- ============================================================

INSERT INTO transactions
(transaction_reference, sender_account_id, receiver_account_id,
 transaction_type_id, currency_id, amount, transaction_status,
 remarks, transaction_time)
VALUES
('ST2_MULE_0001', 1, 5, 3, 1, 7200.00, 'Success',
 'SYNTHETIC mule-network scenario - incoming source A', '2026-11-21 11:00:00'),
('ST2_MULE_0002', 2, 5, 3, 1, 8400.00, 'Success',
 'SYNTHETIC mule-network scenario - incoming source B', '2026-11-21 11:04:00'),
('ST2_MULE_0003', 1, 5, 6, 1, 6900.00, 'Success',
 'SYNTHETIC mule-network scenario - repeated incoming source A', '2026-11-21 11:08:00'),
('ST2_MULE_0004', 2, 5, 6, 1, 7600.00, 'Success',
 'SYNTHETIC mule-network scenario - repeated incoming source B', '2026-11-21 11:12:00'),
('ST2_MULE_0005', 5, 2, 4, 1, 27000.00, 'Success',
 'SYNTHETIC mule-network scenario - consolidated onward transfer', '2026-11-21 11:19:00');

-- ============================================================
-- SCENARIO 3: TRANSACTION STRUCTURING PATTERN
-- Four repeated transfers of INR 4,900 occur within one hour. The amount
-- is intentionally below INR 5,000 per transfer, while the cumulative
-- amount is INR 19,600. This is a pattern to investigate, not a universal
-- legal or regulatory threshold.
-- ============================================================

INSERT INTO transactions
(transaction_reference, sender_account_id, receiver_account_id,
 transaction_type_id, currency_id, amount, transaction_status,
 remarks, transaction_time)
VALUES
('ST2_STRUCT_0001', 1, 5, 3, 1, 4900.00, 'Success',
 'SYNTHETIC structuring test - transfer 1 of 4', '2026-11-22 14:00:00'),
('ST2_STRUCT_0002', 1, 5, 3, 1, 4900.00, 'Success',
 'SYNTHETIC structuring test - transfer 2 of 4', '2026-11-22 14:12:00'),
('ST2_STRUCT_0003', 1, 5, 3, 1, 4900.00, 'Success',
 'SYNTHETIC structuring test - transfer 3 of 4', '2026-11-22 14:24:00'),
('ST2_STRUCT_0004', 1, 5, 3, 1, 4900.00, 'Success',
 'SYNTHETIC structuring test - transfer 4 of 4', '2026-11-22 14:36:00');

-- ============================================================
-- SCENARIO 4: LEGITIMATE HIGH-VALUE CONTROL
-- A single high-value transfer between two INR accounts is included as
-- a control. High value alone should not automatically mean fraud.
-- ============================================================

INSERT INTO transactions
(transaction_reference, sender_account_id, receiver_account_id,
 transaction_type_id, currency_id, amount, transaction_status,
 remarks, transaction_time)
VALUES
('ST2_CONTROL_0001', 1, 2, 4, 1, 250000.00, 'Success',
 'SYNTHETIC legitimate high-value control transfer', '2026-11-23 12:30:00');

-- ============================================================
-- ADD DEVICE / CHANNEL / NETWORK CONTEXT
-- Context is stored separately from the core transaction ledger.
-- A repeated device fingerprint can be one signal for investigation;
-- it must not be treated as conclusive proof of a shared criminal actor.
-- ============================================================

INSERT INTO transaction_context
(transaction_id, channel, device_fingerprint, ip_address,
 origin_country_code, recipient_bank_name, session_reference,
 beneficiary_id, context_recorded_at)
SELECT t.transaction_id, x.channel, x.device_fingerprint, x.ip_address,
       x.origin_country_code, x.recipient_bank_name, x.session_reference,
       NULL, x.context_recorded_at
FROM (
    SELECT 'ST2_APP_0001' AS transaction_reference, 'UPI_APP' AS channel,
           'DEVICE-VICTIM-001' AS device_fingerprint, '203.0.113.10' AS ip_address,
           'IN' AS origin_country_code, 'Example Bank' AS recipient_bank_name,
           'SESSION-APP-001' AS session_reference,
           CAST('2026-11-20 10:00:01' AS DATETIME) AS context_recorded_at
    UNION ALL SELECT 'ST2_APP_0002', 'MOBILE_BANKING', 'DEVICE-MULE-005',
           '203.0.113.55', 'IN', 'Example Bank', 'SESSION-MULE-001',
           CAST('2026-11-20 10:09:01' AS DATETIME)
    UNION ALL SELECT 'ST2_MULE_0001', 'UPI_APP', 'DEVICE-SOURCE-001',
           '203.0.113.11', 'IN', 'Example Bank', 'SESSION-MULE-002',
           CAST('2026-11-21 11:00:01' AS DATETIME)
    UNION ALL SELECT 'ST2_MULE_0002', 'UPI_APP', 'DEVICE-SOURCE-002',
           '203.0.113.12', 'IN', 'Example Bank', 'SESSION-MULE-003',
           CAST('2026-11-21 11:04:01' AS DATETIME)
    UNION ALL SELECT 'ST2_MULE_0003', 'MOBILE_BANKING', 'DEVICE-SOURCE-001',
           '203.0.113.11', 'IN', 'Example Bank', 'SESSION-MULE-004',
           CAST('2026-11-21 11:08:01' AS DATETIME)
    UNION ALL SELECT 'ST2_MULE_0004', 'UPI_APP', 'DEVICE-SOURCE-002',
           '203.0.113.12', 'IN', 'Example Bank', 'SESSION-MULE-005',
           CAST('2026-11-21 11:12:01' AS DATETIME)
    UNION ALL SELECT 'ST2_MULE_0005', 'MOBILE_BANKING', 'DEVICE-MULE-005',
           '203.0.113.55', 'IN', 'Example Bank', 'SESSION-MULE-006',
           CAST('2026-11-21 11:19:01' AS DATETIME)
    UNION ALL SELECT 'ST2_STRUCT_0001', 'UPI_APP', 'DEVICE-SOURCE-001',
           '203.0.113.11', 'IN', 'Example Bank', 'SESSION-STRUCT-001',
           CAST('2026-11-22 14:00:01' AS DATETIME)
    UNION ALL SELECT 'ST2_STRUCT_0002', 'UPI_APP', 'DEVICE-SOURCE-001',
           '203.0.113.11', 'IN', 'Example Bank', 'SESSION-STRUCT-002',
           CAST('2026-11-22 14:12:01' AS DATETIME)
    UNION ALL SELECT 'ST2_STRUCT_0003', 'UPI_APP', 'DEVICE-SOURCE-001',
           '203.0.113.11', 'IN', 'Example Bank', 'SESSION-STRUCT-003',
           CAST('2026-11-22 14:24:01' AS DATETIME)
    UNION ALL SELECT 'ST2_STRUCT_0004', 'UPI_APP', 'DEVICE-SOURCE-001',
           '203.0.113.11', 'IN', 'Example Bank', 'SESSION-STRUCT-004',
           CAST('2026-11-22 14:36:01' AS DATETIME)
    UNION ALL SELECT 'ST2_CONTROL_0001', 'INTERNET_BANKING', 'DEVICE-CONTROL-001',
           '203.0.113.99', 'IN', 'Example Bank', 'SESSION-CONTROL-001',
           CAST('2026-11-23 12:30:01' AS DATETIME)
) AS x
JOIN transactions AS t
  ON t.transaction_reference = x.transaction_reference;

-- ============================================================
-- CREATE A CUSTOMER-REPORTED APP-SCAM CASE
-- This creates a case and a report linked to the synthetic victim and
-- transaction. It does not automatically mark the transaction as proven
-- fraud; the report is an allegation to be investigated.
-- ============================================================

INSERT INTO fraud_cases
(case_reference, case_type, priority, case_status, case_summary,
 assigned_employee_id, opened_at)
VALUES
('CASE-ST2-APP-0001', 'APP_SCAM', 'HIGH', 'OPEN',
 'Synthetic customer report: victim states they were manipulated into authorizing a payment; onward movement requires investigation.',
 2, '2026-11-20 11:00:00');

INSERT INTO fraud_case_accounts
(case_id, account_id, involvement_role)
SELECT fc.case_id, x.account_id, x.involvement_role
FROM fraud_cases AS fc
CROSS JOIN (
    SELECT 1 AS account_id, 'VICTIM' AS involvement_role
    UNION ALL SELECT 5, 'BENEFICIARY'
    UNION ALL SELECT 2, 'COUNTERPARTY'
) AS x
WHERE fc.case_reference = 'CASE-ST2-APP-0001';

INSERT INTO fraud_case_transactions
(case_id, transaction_id, relevance_note)
SELECT fc.case_id, t.transaction_id,
       CASE t.transaction_reference
           WHEN 'ST2_APP_0001' THEN 'Reported victim-authorized payment in synthetic scenario'
           WHEN 'ST2_APP_0002' THEN 'Rapid onward transfer after reported payment'
       END
FROM fraud_cases AS fc
JOIN transactions AS t
  ON t.transaction_reference IN ('ST2_APP_0001', 'ST2_APP_0002')
WHERE fc.case_reference = 'CASE-ST2-APP-0001';

INSERT INTO fraud_reports
(case_id, customer_id, scam_type, reported_loss, currency_id,
 incident_at, reported_at, customer_statement, report_status)
SELECT fc.case_id, 1, 'APP_SCAM', 18000.00, 1,
       '2026-11-20 10:00:00', '2026-11-20 10:45:00',
       'SYNTHETIC TEST REPORT: customer states they were persuaded to authorize a payment of INR 18,000.',
       'RECEIVED'
FROM fraud_cases AS fc
WHERE fc.case_reference = 'CASE-ST2-APP-0001';

-- ============================================================
-- VALIDATION QUERIES
-- Expected scenario transaction count: 12
-- Expected context rows: 12
-- Expected APP-scam report rows for this case: 1
-- ============================================================

SELECT
    COUNT(*) AS scenario_transaction_count,
    SUM(transaction_status = 'Success') AS successful_transactions,
    SUM(amount) AS total_scenario_amount_in_inr
FROM transactions
WHERE transaction_reference LIKE 'ST2_%';

SELECT
    t.transaction_reference,
    t.sender_account_id,
    t.receiver_account_id,
    t.amount,
    t.currency_id,
    t.transaction_time,
    tc.channel,
    tc.device_fingerprint,
    tc.ip_address
FROM transactions AS t
LEFT JOIN transaction_context AS tc
    ON tc.transaction_id = t.transaction_id
WHERE t.transaction_reference LIKE 'ST2_%'
ORDER BY t.transaction_time;

SELECT
    fc.case_reference,
    fc.case_type,
    fc.priority,
    fr.scam_type,
    fr.reported_loss,
    fr.report_status
FROM fraud_cases AS fc
JOIN fraud_reports AS fr
    ON fr.case_id = fc.case_id
WHERE fc.case_reference = 'CASE-ST2-APP-0001';
