-- GL Interface APEX Application DDL

-- =====================================================================
-- 1. Tables
-- =====================================================================

CREATE TABLE gl_if_batch (
    batch_id        NUMBER        NOT NULL,
    batch_name      VARCHAR2(100) NOT NULL,
    source_system   VARCHAR2(50),
    status          VARCHAR2(30)  NOT NULL,
    record_count    NUMBER        DEFAULT 0,
    error_count     NUMBER        DEFAULT 0,
    comments        VARCHAR2(4000),
    created_by      VARCHAR2(100) NOT NULL,
    created_dt      DATE          DEFAULT SYSDATE NOT NULL,
    last_updated_by VARCHAR2(100),
    last_updated_dt DATE,
    CONSTRAINT pk_gl_if_batch PRIMARY KEY (batch_id)
);

CREATE TABLE gl_if_stg (
    stg_id           NUMBER         NOT NULL,
    batch_id         NUMBER         NOT NULL,
    ledger           VARCHAR2(30),
    account          VARCHAR2(30),
    cost_center      VARCHAR2(30),
    product          VARCHAR2(30),
    currency_code    VARCHAR2(15),
    debit_amt        NUMBER(18,2),
    credit_amt       NUMBER(18,2),
    effective_date   DATE,
    period_name      VARCHAR2(30),
    line_description VARCHAR2(240),
    status           VARCHAR2(30)   DEFAULT 'PENDING',
    error_msg        VARCHAR2(4000),
    source_reference VARCHAR2(100),
    created_by       VARCHAR2(100)  NOT NULL,
    created_dt       DATE           DEFAULT SYSDATE NOT NULL,
    last_updated_by  VARCHAR2(100),
    last_updated_dt  DATE,
    CONSTRAINT pk_gl_if_stg PRIMARY KEY (stg_id),
    CONSTRAINT fk_gl_if_stg_batch FOREIGN KEY (batch_id)
        REFERENCES gl_if_batch (batch_id)
);

-- =====================================================================
-- 2. Sequences
-- =====================================================================

CREATE SEQUENCE seq_gl_if_batch
    START WITH 1
    INCREMENT BY 1
    NOCACHE
    NOCYCLE;

CREATE SEQUENCE seq_gl_if_stg
    START WITH 1
    INCREMENT BY 1
    NOCACHE
    NOCYCLE;

-- =====================================================================
-- 3. View(s)
-- =====================================================================

CREATE OR REPLACE VIEW v_gl_if_batch_summary AS
SELECT
    b.batch_id,
    b.batch_name,
    b.source_system,
    b.status,
    b.record_count,
    b.error_count,
    b.created_by,
    b.created_dt,
    b.last_updated_by,
    b.last_updated_dt,
    SUM(NVL(s.debit_amt, 0))  AS total_debits,
    SUM(NVL(s.credit_amt, 0)) AS total_credits
FROM gl_if_batch b
LEFT JOIN gl_if_stg s
    ON s.batch_id = b.batch_id
GROUP BY
    b.batch_id,
    b.batch_name,
    b.source_system,
    b.status,
    b.record_count,
    b.error_count,
    b.created_by,
    b.created_dt,
    b.last_updated_by,
    b.last_updated_dt;
