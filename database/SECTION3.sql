-- Display every transaction with sender account and receiver account numbers.
SELECT t.sender_account_id, t.receiver_account_id, t.transaction_id, t.transaction_status, t.remarks, t.transaction_time
FROM transactions t
JOIN accounts sa
ON sa.account_id = t.sender_account_id
JOIN accounts ra
ON ra.account_id = t.receiver_account_id;

-- Find all successful transactions.
SELECT transaction_id, transaction_reference, transaction_status, transaction_time, remarks
FROM transactions
WHERE transaction_status = 'Success';

-- Find transactions having amount ≥ 710 lakh.
SELECT transaction_id, transaction_reference, transaction_status, remarks, transaction_time, amount
FROM transactions
WHERE amount >= 71000000;

-- Find the top 5 highest-value transactions.
SELECT transaction_id, transaction_reference, remarks, transaction_status, transaction_time, amount
FROM transactions
ORDER BY amount DESC
LIMIT 5;

-- Find the total transaction amount for each transaction type.
SELECT p.transaction_type_id, p.transaction_type_name, SUM(t.amount) AS total_transactions_amount
FROM transactions t
JOIN transaction_types p
ON p.transaction_type_id = t.transaction_type_id
GROUP BY p.transaction_type_name, p.transaction_type_id;


-- Find the number of transactions for each transaction type.
SELECT COUNT(t.transaction_id) AS no_of_transac, p.transaction_type_name, p.transaction_type_id
FROM transactions t
JOIN transaction_types p
ON p.transaction_type_id = t.transaction_type_id
GROUP BY p.transaction_type_name, transaction_type_id;

-- Find the average transaction amount for each transaction type.
SELECT p.transaction_type_name, p.transaction_type_id, AVG(t.amount) AS avg_t_amount
FROM transactions t
JOIN transaction_types p
ON p.transaction_type_id = t.transaction_type_id
GROUP BY p.transaction_type_name, transaction_type_id;

-- Find the total transaction amount for each currency.
SELECT c.currency_id, c.currency_name, SUM(t.amount) AS total_transaction_amount
FROM transactions t
JOIN currencies c
ON t.currency_id = c.currency_id
GROUP BY c.currency_name, c.currency_id;

-- Find transactions made within a specific date range.
SELECT transaction_id, transaction_reference, transaction_status, remarks, transaction_time
FROM transactions t
WHERE MONTH(transaction_time) BETWEEN 08 AND 09;

-- Find the monthly transaction count and total transaction amount.
SELECT 
    YEAR(t.transaction_time) AS transaction_year,
    MONTH(t.transaction_time) AS transaction_month,
    COUNT(t.transaction_id) AS monthly_transactions_count,
    SUM(t.amount) AS total_transactions_amount
FROM transactions t
GROUP BY 
    YEAR(t.transaction_time),
    MONTH(t.transaction_time)
ORDER BY 
    transaction_year,
    transaction_month;




