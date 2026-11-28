# 🏦 SecureTransact 2.0
### Banking Compliance, Fraud Detection & Transaction Intelligence System

SecureTransact 2.0 is an advanced SQL-based banking compliance and fraud intelligence system built using MySQL 8.0.

The project simulates how financial institutions manage banking operations, monitor suspicious transactions, identify potential fraud patterns, assess transaction and account-level risk, and maintain investigation records.

Unlike a basic banking database that only stores customer and transaction information, SecureTransact goes further by analyzing transaction behaviour, identifying suspicious activities, generating explainable risk scores, tracing multi-hop fund flows, and supporting structured fraud investigations.

The project demonstrates practical database design, advanced SQL programming, fraud monitoring logic, data integrity, auditing, and analytical reporting.

---

## 📌 Project Overview

The main objective of SecureTransact 2.0 is to simulate a banking database that not only manages financial transactions but also helps identify transactions and accounts that may require further investigation.

The system combines traditional banking operations with a rule-based fraud intelligence layer.

It focuses on three major areas:

- **Banking Operations:** Managing customers, accounts, branches, employees, and financial transactions.
- **Fraud Intelligence:** Detecting suspicious transaction patterns, analysing account behaviour, tracing fund movements, and calculating risk scores.
- **Investigation Management:** Creating investigation cases, tracking their status, maintaining activity history, and monitoring investigation priorities.

All fraud detection and risk assessment mechanisms are rule-based SQL implementations. They provide investigation signals and do not independently confirm fraudulent activity.

---

## ✨ Key Features

### 1. Core Banking Management
- Customer Management with KYC details
- Multi-Branch Banking Database Design
- Account Creation and Balance Management
- Deposit and Withdrawal Operations
- Secure Fund Transfers using Stored Procedures
- Beneficiary Management
- Multi-Currency Transaction Support
- Customer Transaction History

### 2. Compliance Monitoring & Auditing
- Automatic Compliance Alerts for High-Value Transactions
- Audit Logging using Database Triggers
- Customer and Account Activity Tracking
- Employee-Based Investigation Assignment
- Transaction Monitoring and Reporting

### 3. Fraud Detection & Intelligence
- Fraud Intelligence Foundation
- Realistic Fraud Scenario Simulation
- Suspicious Transaction Pattern Detection
- Multi-Hop Fund Flow Tracing
- Behavioural Anomaly Detection
- Transaction Risk Scoring Engine
- Explainable Risk Assessment
- Account-Level Fraud Intelligence and Risk Profiling

### 4. Fraud Investigation & Case Management
- Automatic Creation of Investigation Cases for High-Risk Transactions
- Investigation Case Status Tracking
- Investigator Assignment
- Investigation Findings and Resolution Records
- Case Activity History and Audit Trail
- Investigation Priority and SLA Monitoring
- Fraud and False-Positive Outcome Tracking

### 5. Advanced SQL Analytics
- Customer and Account Analysis
- High-Value Transaction Monitoring
- Ranking and Running Totals
- Branch-Wise Reporting
- Transaction Risk Distribution
- Account-Level Risk Aggregation
- Fraud Indicator Analysis
- Investigation Workload Reporting

---

## 🛠 Technologies Used

| Category | Technology |
|---|---|
| Database | MySQL 8.0 |
| Query Language | SQL |
| Database Design | Relational Database (RDBMS) |
| IDE | MySQL Workbench |
| Version Control | Git & GitHub |
| Documentation | Markdown |

---

## 💡 SQL & DBMS Concepts Demonstrated

| Concept | Application |
|---|---|
| Database Design & Normalization | Organizing banking and fraud-related data into related tables |
| Primary Keys & Foreign Keys | Maintaining relationships and data integrity |
| Constraints | UNIQUE, CHECK, NOT NULL, DEFAULT |
| Joins | Combining customer, account, transaction, and fraud records |
| Self Joins | Analysing relationships between transaction accounts |
| Aggregate Functions | Calculating transaction counts, averages, and risk totals |
| GROUP BY & HAVING | Grouping and filtering analytical results |
| Subqueries | Retrieving latest assessments and filtering suspicious records |
| Common Table Expressions (CTEs) | Simplifying complex analytical queries |
| Window Functions | Ranking, running totals, and transaction analysis |
| Stored Procedures | Managing fund transfers and banking operations |
| Triggers | Automating compliance alerts and audit logging |
| Views | Creating reusable reports |
| Indexes | Improving query performance |
| Transactions | Maintaining atomic banking operations using COMMIT and ROLLBACK |
| Temporary Tables | Storing intermediate fraud analysis results |
| JSON Functions | Maintaining explainable risk assessment details |
| UNION ALL | Combining sender and receiver transaction exposure |
| CASE Statements | Implementing fraud severity and risk classification |
| INFORMATION_SCHEMA | Inspecting database structure and metadata |

---

## 🗄 Database Schema

The project begins with **12 core banking tables**, representing the main banking entities.

Additional tables support fraud intelligence, transaction risk assessments, account risk history, and investigation case management.

### Core Banking Tables

| Table | Purpose |
|---|---|
| branches | Stores information about bank branches in different cities and countries. |
| employees | Maintains employee records responsible for banking operations and investigations. |
| customers | Stores customer information, KYC status, and contact details. |
| account_types | Defines account categories such as Savings and Current. |
| currencies | Stores supported transaction currencies. |
| accounts | Maintains customer accounts, balances, branch information, and account status. |
| beneficiaries | Stores beneficiary details for fund transfers. |
| transaction_types | Defines transaction modes such as UPI, NEFT, RTGS, IMPS, and SWIFT. |
| transactions | Records financial transactions between accounts. |
| compliance_alerts | Stores alerts generated for suspicious or high-value transactions. |
| investigations | Tracks compliance investigations assigned to employees. |
| audit_logs | Maintains records of important database activities. |

### Fraud Intelligence & Investigation Tables

The extended fraud intelligence layer introduces additional tables, including:

| Table | Purpose |
|---|---|
| fraud_detection_runs | Tracks individual fraud detection and risk assessment executions. |
| fraud_indicators | Stores suspicious activity indicators generated by detection rules. |
| transaction_risk_assessments | Stores transaction-level risk scores and their explanations. |
| account_risk_history | Maintains historical account-level risk assessments. |
| fraud_cases | Stores investigation cases created from high-risk transaction assessments. |
| fraud_case_activity | Maintains a chronological history of investigation activities. |

Additional supporting tables are used for fraud intelligence configuration and detection modules.

---

## 🔗 Entity Relationships

The database follows relational database principles using primary keys and foreign keys.

The main relationships include:

- One customer can own multiple bank accounts.
- Each account belongs to a particular branch and account type.
- Each transaction is associated with a sender account and a receiver account.
- Each transaction is associated with a transaction type and currency.
- High-value transactions can automatically generate compliance alerts.
- Compliance investigations can be assigned to employees.
- Fraud indicators are linked to the transactions they identify.
- One transaction can have multiple historical risk assessments.
- Account risk history maintains risk snapshots for individual accounts.
- Fraud cases are linked to their source transaction and risk assessment.
- Each fraud case can have multiple activity history records.

These relationships help maintain consistency and allow information to be retrieved across different modules.

---

## 🔍 Fraud Detection & Risk Intelligence

One of the major components of SecureTransact 2.0 is its fraud intelligence layer.

Instead of simply checking individual transactions, the system analyses multiple indicators to identify potentially suspicious behaviour.

### 1. Fraud Scenario Simulation
Introduces realistic sample scenarios to test the fraud detection modules, including suspicious transaction patterns.

### 2. Multi-Hop Fund Flow Tracing
Tracks the movement of funds across multiple accounts to identify possible layering and pass-through patterns.

### 3. Behavioural Anomaly Detection
Compares recent transaction activity with historical customer transaction behaviour to identify unusual amounts and patterns.

### 4. Transaction Risk Scoring
Combines different fraud indicators into an explainable risk score between 0 and 100.

The scoring engine uses severity-based weights:

| Severity | Points |
|---|---:|
| CRITICAL | 35 |
| HIGH | 25 |
| MEDIUM | 15 |
| LOW | 8 |

Additional distinct fraud rules contribute corroboration points, and the final score is capped at 100.

### 5. Fraud Investigation Case Management
Automatically creates investigation cases for transactions with high or critical risk scores.

It supports:
- Case assignment
- Investigation status updates
- Findings and resolution notes
- Case activity history
- Investigation priority tracking
- SLA monitoring

### 6. Account-Level Risk Profiling
Combines transaction risk assessments and fraud indicators to calculate an overall account-level risk score.

It considers:
- Number of assessed transactions
- Average transaction risk
- Maximum transaction risk
- High and critical transactions
- Fraud indicator counts
- Distinct fraud detection rules

The system maintains historical account risk snapshots for further analysis.

**Note:** All fraud scoring mechanisms are rule-based and designed for demonstration and investigation prioritization. A high risk score is not proof of fraud.

---

## 📂 Project Structure

```text
SecureTransact/
│
├── README.md
├── LICENSE
├── .gitignore
│
├── sql/
│   ├── 01_create_database.sql
│   ├── 02_create_tables.sql
│   ├── 03_insert_master_data.sql
│   ├── 04_insert_sample_data.sql
│   ├── 05_views.sql
│   ├── 06_stored_procedures.sql
│   ├── 07_triggers.sql
│   ├── 08_indexes.sql
│   ├── 09_reports.sql
│   ├── 10_test_queries.sql
│   ├── 11_advanced_sql_queries.sql
│   │
│   ├── 12_fraud_intelligence_foundation.sql
│   ├── 13_fraud_scenario_simulation.sql
│   ├── 14_*.sql
│   ├── 15_*.sql
│   ├── 16_*.sql
│   ├── 17_*.sql
│   ├── 18_transaction_risk_scoring.sql
│   ├── 19_fraud_case_management.sql
│   └── 20_account_risk_profiling.sql
│
└── docs/
    ├── er-diagram.png
    ├── database-tables.png
    ├── transaction-reports/
    ├── stored-procedures/
    ├── compliance-alerts/
    ├── fraud-detection/
    ├── risk-assessments/
    └── investigation-reports/
```

*The filenames shown with wildcards are placeholders for the corresponding detection modules. Use the actual filenames present in the repository.*

---

## 🚀 How to Run the Project

### Prerequisites

Before running the project, ensure the following software is installed:

- MySQL Server 8.0+
- MySQL Workbench
- Git (optional, for cloning the repository)

### 1. Clone the Repository

```bash
git clone https://github.com/ChekkillaTanisha/SecureTransact-Banking-Database.git
```

### 2. Open MySQL Workbench

Connect to your local MySQL Server.

### 3. Execute SQL Scripts in Order

Execute the SQL files sequentially, starting with the original banking database scripts.

**Core Banking Setup:**
1. Database creation
2. Table creation
3. Master data insertion
4. Sample data insertion
5. Views
6. Stored procedures
7. Triggers
8. Indexes
9. Reports
10. Test queries
11. Advanced SQL queries

**Fraud Intelligence Setup:**

Execute Files 12–20 in their intended order.

These modules depend on the original banking schema, sample data, and previously created fraud intelligence tables.

Important: Some modules use session variables and temporary tables. Execute the complete script in the same MySQL session where required. Do not run dependent sections independently without creating their prerequisite tables.

### 4. Verify Database Creation

```sql
USE secure_transact_db;

SHOW TABLES;

SELECT COUNT(*) AS total_customers
FROM customers;

SELECT COUNT(*) AS total_accounts
FROM accounts;

SELECT COUNT(*) AS total_transactions
FROM transactions;

SELECT *
FROM transaction_risk_assessments;

SELECT *
FROM account_risk_history;

SELECT *
FROM fraud_cases;
```

If the scripts execute successfully, you can explore the banking operations, fraud indicators, risk assessments, and investigation records.

---

## 📊 Project Highlights

| Module | What It Demonstrates |
|---|---|
| Banking Database | Relational database design and normalization |
| Transaction Processing | Stored procedures and transaction management |
| Compliance Monitoring | Automated alerts and triggers |
| Audit Management | Database auditing and traceability |
| Fraud Detection | Rule-based suspicious activity detection |
| Fund Flow Analysis | Multi-hop transaction tracing |
| Behavioural Analysis | Historical transaction comparison |
| Risk Scoring | Explainable transaction risk assessment |
| Case Management | Investigation workflow and activity history |
| Account Risk Profiling | Aggregated account-level risk analysis |

---

## 🚀 Future Enhancements

Although SecureTransact 2.0 demonstrates several banking and fraud intelligence concepts, it can be extended further.

Possible improvements include:

- Machine Learning-based fraud detection.
- Real-time transaction monitoring.
- Role-Based Access Control (RBAC).
- Interactive dashboards using Power BI or Tableau.
- Integration with a Java, Python, or web application.
- REST API integration for banking operations.
- Automated email and SMS notifications.
- More advanced multi-currency exchange rate handling.
- Historical fraud pattern analysis using larger datasets.
- Automated model evaluation using confirmed investigation outcomes.

---

## 👩‍💻 Author

**Tanisha Chekkilla**

B.Tech in Computer Science and Technology  
Usha Mittal Institute of Technology, Mumbai

---

⭐ If you find this project interesting, consider giving the repository a star!