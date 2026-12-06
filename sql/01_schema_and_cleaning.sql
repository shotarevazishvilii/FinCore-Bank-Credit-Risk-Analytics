/* ============================================================================
   PROJECT: FinCore Bank — Credit Portfolio & NPL Risk Analytics
   FILE:    01_schema_and_cleaning.sql
   DIALECT: PostgreSQL (Supabase)
============================================================================
   DESC:    Relational database schema creation (DDL), referential integrity 
            constraints, staging table setup, and performance indexing.
============================================================================ */

-- ============================================================================
-- 1. DIMENSION TABLES
-- ============================================================================

-- 1.1 Customers Dimension Table
CREATE TABLE customers (
    customer_id VARCHAR(20) PRIMARY KEY,
    full_name VARCHAR(100) NOT NULL,
    age INT CHECK (age >= 18 AND age <= 100),
    monthly_income NUMERIC(10, 2), -- Nullable to accommodate raw data anomalies prior to cleaning
    employment_type VARCHAR(50),
    region VARCHAR(50),
    credit_score INT CHECK (credit_score BETWEEN 300 AND 850),
    registration_date DATE NOT NULL
);

-- 1.2 Loan Products Lookup Table
CREATE TABLE loan_products (
    product_id VARCHAR(10) PRIMARY KEY,
    product_name VARCHAR(50) NOT NULL,
    base_interest_rate NUMERIC(5, 2) NOT NULL,
    max_term_months INT NOT NULL
);


-- ============================================================================
-- 2. FACT & STAGING TABLES
-- ============================================================================

-- 2.1 Originated Loans Fact Table
CREATE TABLE loans (
    loan_id VARCHAR(20) PRIMARY KEY,
    customer_id VARCHAR(20) REFERENCES customers(customer_id) ON DELETE CASCADE,
    product_id VARCHAR(10) REFERENCES loan_products(product_id),
    loan_amount NUMERIC(12, 2) NOT NULL,
    issue_date DATE NOT NULL,
    term_months INT NOT NULL,
    interest_rate NUMERIC(5, 2) NOT NULL,
    monthly_installment NUMERIC(10, 2) NOT NULL,
    loan_status VARCHAR(20) NOT NULL
);

-- 2.2 Raw Repayment Schedule & Actuals (Staging Table)
-- Note: PRIMARY KEY constraint is intentionally omitted on repayment_id to allow 
-- ingestion of raw CSV records containing duplicates for downstream deduplication.
CREATE TABLE repayments_raw (
    repayment_id VARCHAR(20),
    loan_id VARCHAR(20) REFERENCES loans(loan_id) ON DELETE CASCADE,
    installment_number INT NOT NULL,
    due_date DATE NOT NULL,
    payment_date DATE,
    due_amount NUMERIC(10, 2) NOT NULL,
    paid_amount NUMERIC(10, 2)
);


-- ============================================================================
-- 3. PERFORMANCE INDEXING
-- ============================================================================

CREATE INDEX idx_loans_customer_id ON loans(customer_id);
CREATE INDEX idx_loans_issue_date ON loans(issue_date);
CREATE INDEX idx_repayments_loan_id ON repayments_raw(loan_id);
CREATE INDEX idx_repayments_due_date ON repayments_raw(due_date);






/* ============================================================================
   DESC:    Data quality audit, anomaly remediation, statistical imputation,
            deduplication, and production table creation.
============================================================================ */

-- ============================================================================
-- 1. DATA QUALITY AUDIT
-- Objective: Quantify baseline record counts and identify anomalies prior to ETL
-- ============================================================================

-- 1.1 Baseline record counts across all tables
SELECT 'customers' AS table_name, COUNT(*) AS row_count FROM customers
UNION ALL
SELECT 'loan_products', COUNT(*) FROM loan_products
UNION ALL
SELECT 'loans', COUNT(*) FROM loans
UNION ALL
SELECT 'repayments_raw', COUNT(*) FROM repayments_raw;

-- 1.2 Text standardization and missing value (NULL) check in customers
SELECT 
    employment_type,
    COUNT(*) AS record_count,
    COUNT(*) FILTER (WHERE monthly_income IS NULL) AS missing_income_count,
    COUNT(*) FILTER (WHERE region IS NULL) AS missing_region_count
FROM customers
GROUP BY employment_type
ORDER BY employment_type;

-- 1.3 Logical date anomaly check (loans originated prior to customer registration)
SELECT 
    COUNT(*) AS invalid_issue_date_count
FROM loans l
JOIN customers c ON l.customer_id = c.customer_id
WHERE l.issue_date < c.registration_date;

-- 1.4 Duplicate records and monetary anomaly check in repayments_raw
SELECT 
    COUNT(*) AS total_rows,
    COUNT(DISTINCT repayment_id) AS unique_repayments,
    COUNT(*) - COUNT(DISTINCT repayment_id) AS duplicate_rows_count,
    COUNT(*) FILTER (WHERE paid_amount < 0) AS negative_payments_count,
    COUNT(*) FILTER (WHERE paid_amount > due_amount * 1.5) AS overpayment_anomalies_count
FROM repayments_raw;


-- ============================================================================
-- 2. DATA CLEANING & TRANSFORMATION (TRANSACTIONAL ETL)
-- Wrapped in BEGIN/COMMIT to ensure atomicity and prevent partial updates
-- ============================================================================

BEGIN;

-- 2.1 Customers: Text standardization (trim whitespace and normalize casing)
UPDATE customers
SET 
    employment_type = CASE 
        WHEN LOWER(TRIM(employment_type)) = 'salaried' THEN 'Salaried'
        WHEN LOWER(TRIM(employment_type)) = 'self-employed' THEN 'Self-Employed'
        WHEN LOWER(TRIM(employment_type)) = 'business_owner' THEN 'Business_Owner'
        WHEN LOWER(TRIM(employment_type)) = 'unemployed' THEN 'Unemployed'
        ELSE INITCAP(TRIM(employment_type))
    END,
    region = COALESCE(NULLIF(TRIM(region), ''), 'Unknown');

-- 2.2 Customers: Median income imputation grouped by employment_type
-- Note: Median (PERCENTILE_CONT) is used instead of mean to prevent distortion from income outliers.
WITH median_incomes AS (
    SELECT 
        employment_type,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY monthly_income) AS median_inc
    FROM customers
    WHERE monthly_income IS NOT NULL
    GROUP BY employment_type
)
UPDATE customers c
SET monthly_income = ROUND(m.median_inc::NUMERIC, 2)
FROM median_incomes m
WHERE c.employment_type = m.employment_type
  AND c.monthly_income IS NULL;

-- 2.3 Customers & Loans: Align customer registration_date with earliest loan origination date
WITH earliest_loans AS (
    SELECT 
        customer_id,
        MIN(issue_date) AS first_loan_date
    FROM loans
    GROUP BY customer_id
)
UPDATE customers c
SET registration_date = el.first_loan_date
FROM earliest_loans el
WHERE c.customer_id = el.customer_id
  AND c.registration_date > el.first_loan_date;

-- 2.4 Repayments: Build clean, deduplicated production table with capped monetary anomalies
DROP TABLE IF EXISTS repayments;

CREATE TABLE repayments AS
WITH deduplicated_repayments AS (
    SELECT 
        repayment_id,
        loan_id,
        installment_number,
        due_date,
        payment_date,
        due_amount,
        -- Monetary anomaly remediation:
        -- 1) Floor negative payments at 0.00
        -- 2) Cap extreme overpayments (> 1.5x due_amount) at the scheduled due_amount
        CASE 
            WHEN paid_amount < 0 THEN 0.00
            WHEN paid_amount > due_amount * 1.5 THEN due_amount
            ELSE paid_amount
        END AS cleaned_paid_amount,
        -- Deduplication ranking: Prioritize records with a confirmed payment_date
        ROW_NUMBER() OVER (
            PARTITION BY repayment_id 
            ORDER BY payment_date DESC NULLS LAST, paid_amount DESC NULLS LAST
        ) AS rn
    FROM repayments_raw
)
SELECT 
    repayment_id,
    loan_id,
    installment_number,
    due_date,
    payment_date,
    due_amount,
    cleaned_paid_amount AS paid_amount
FROM deduplicated_repayments
WHERE rn = 1;

-- 2.5 Apply primary/foreign key constraints and performance indexes to production table
ALTER TABLE repayments ADD PRIMARY KEY (repayment_id);
ALTER TABLE repayments ADD CONSTRAINT fk_repayments_loan FOREIGN KEY (loan_id) REFERENCES loans(loan_id) ON DELETE CASCADE;

CREATE INDEX idx_clean_repayments_loan_id ON repayments(loan_id);
CREATE INDEX idx_clean_repayments_due_date ON repayments(due_date);
CREATE INDEX idx_clean_repayments_payment_date ON repayments(payment_date);

-- Optional: Drop raw staging table once audit comparison is complete
-- DROP TABLE repayments_raw;

COMMIT;


-- ============================================================================
-- 3. POST-CLEANING VERIFICATION
-- Objective: Confirm zero remaining anomalies or constraint violations
-- ============================================================================

SELECT 
    (SELECT COUNT(*) FROM customers WHERE monthly_income IS NULL OR region IS NULL) AS remaining_null_customers,
    (SELECT COUNT(DISTINCT employment_type) FROM customers) AS distinct_employment_types,
    (SELECT COUNT(*) FROM loans l JOIN customers c ON l.customer_id = c.customer_id WHERE l.issue_date < c.registration_date) AS remaining_date_anomalies,
    (SELECT COUNT(*) - COUNT(DISTINCT repayment_id) FROM repayments) AS remaining_duplicate_repayments,
    (SELECT COUNT(*) FROM repayments WHERE paid_amount < 0 OR paid_amount > due_amount * 1.5) AS remaining_amount_anomalies;
