# GL Interface Staging APEX Application Plan (f100)

## 1. Functional Scope & Concepts

- **Goal**
  - Load GL data from external source(s) into a **staging table** via APEX.
  - Use **batches** to group one run of data (file, time window, etc.).
  - Support review, correction, and final handoff to downstream processes.

- **Core objects**
  - **Batch** = one interface run (header).
  - **Batch lines** = GL records in staging tied to a batch.

---

## 2. Database Design (Staging Area)

### 2.1 Tables

#### Table: `GL_IF_BATCH`

Batch header table.

```sql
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
```

#### Table: `GL_IF_STG`

Staging table for individual GL lines.

```sql
CREATE TABLE gl_if_stg (
    stg_id          NUMBER         NOT NULL,
    batch_id        NUMBER         NOT NULL,
    ledger          VARCHAR2(30),
    account         VARCHAR2(30),
    cost_center     VARCHAR2(30),
    product         VARCHAR2(30),
    currency_code   VARCHAR2(15),
    debit_amt       NUMBER(18,2),
    credit_amt      NUMBER(18,2),
    effective_date  DATE,
    period_name     VARCHAR2(30),
    line_description VARCHAR2(240),
    status          VARCHAR2(30)   DEFAULT 'PENDING',
    error_msg       VARCHAR2(4000),
    source_reference VARCHAR2(100),
    created_by      VARCHAR2(100)  NOT NULL,
    created_dt      DATE           DEFAULT SYSDATE NOT NULL,
    last_updated_by VARCHAR2(100),
    last_updated_dt DATE,
    CONSTRAINT pk_gl_if_stg PRIMARY KEY (stg_id),
    CONSTRAINT fk_gl_if_stg_batch FOREIGN KEY (batch_id)
        REFERENCES gl_if_batch (batch_id)
);
```

### 2.2 Sequences

```sql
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
```

### 2.3 Optional Views

Example summary view for reporting in APEX.

```sql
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
```

---

## 3. APEX Application Structure

### 3.1 Page 10 – Manage Batches / Start New Batch

- **Purpose**
  - Create and select a batch, see status, and drill into details (Page 20).

#### 3.1.1 Page Items

Page 10 can be mostly driven by region items, but common items include:

- `P10_BATCH_NAME`
  - Type: Text Field (required).

- `P10_SOURCE_SYSTEM`
  - Type: Select List (LOV) or Text Field.
  - Optional; can default from a static LOV or table.

- `P10_COMMENTS`
  - Type: Textarea or Long Text.

#### 3.1.2 Regions

- **Batch List (Interactive Report or Interactive Grid)**
  - Region Type: Interactive Report (IR) or Interactive Grid (IG).
  - Source: `gl_if_batch` or `v_gl_if_batch_summary`.
  - Columns: `BATCH_ID`, `BATCH_NAME`, `SOURCE_SYSTEM`, `STATUS`, `RECORD_COUNT`, `ERROR_COUNT`, `CREATED_BY`, `CREATED_DT`, `LAST_UPDATED_BY`, `LAST_UPDATED_DT`.
  - Row link or button:
    - Link target: Page 20.
    - Set Item: `P20_BATCH_ID = #BATCH_ID#`.

- **Create New Batch (Form)**
  - Region Type: Form (Static Content + items) or a simple Items region.
  - Contains items: `P10_BATCH_NAME`, `P10_SOURCE_SYSTEM`, `P10_COMMENTS`.
  - Button:
    - `Create Batch` (Submit page with button name `CREATE_BATCH`).

#### 3.1.3 Processes / Logic

- **After Submit – Create Batch (button `CREATE_BATCH`)**

  - Process Point: After Submit.
  - Condition: When Button Pressed = `CREATE_BATCH`.
  - Type: PL/SQL Code.

  ```plsql
  DECLARE
      l_batch_id gl_if_batch.batch_id%TYPE;
  BEGIN
      IF :P10_BATCH_NAME IS NULL THEN
          apex_error.add_error(
              p_message          => 'Batch Name is required.',
              p_display_location => apex_error.c_inline_in_notification
          );
          RETURN;
      END IF;

      l_batch_id := seq_gl_if_batch.NEXTVAL;

      INSERT INTO gl_if_batch (
          batch_id,
          batch_name,
          source_system,
          status,
          record_count,
          error_count,
          comments,
          created_by,
          created_dt
      )
      VALUES (
          l_batch_id,
          :P10_BATCH_NAME,
          :P10_SOURCE_SYSTEM,
          'NEW',
          0,
          0,
          :P10_COMMENTS,
          :APP_USER,
          SYSDATE
      );

      -- Redirect to Page 20 for the new batch
      apex_util.redirect_url(
          p_url => apex_page.get_url(
                       p_page   => 20,
                       p_items  => 'P20_BATCH_ID',
                       p_values => l_batch_id)
      );
  END;
  ```

---

### 3.2 Page 20 – Interface GL Data for Batch

- **Purpose**
  - Load, review, correct, validate, and post GL data for a specific batch.

#### 3.2.1 Page Items

- `P20_BATCH_ID`
  - Type: Hidden (or Hidden (Protected)).
  - Required; value passed from Page 10 (`P20_BATCH_ID = #BATCH_ID#`).

- `P20_BATCH_STATUS`
  - Type: Display Only.
  - Source example:

  ```sql
  SELECT status
    FROM gl_if_batch
   WHERE batch_id = :P20_BATCH_ID
  ```

- Optional additional display-only items sourced from `gl_if_batch`:
  - `P20_BATCH_NAME`
  - `P20_SOURCE_SYSTEM`
  - `P20_RECORD_COUNT`
  - `P20_ERROR_COUNT`

#### 3.2.2 Regions

- **Batch Header (Read-Only Form)**
  - Source: `gl_if_batch` for `batch_id = :P20_BATCH_ID`.
  - Shows: name, source, status, counts, created/updated info.
  - Buttons (with conditions based on `P20_BATCH_STATUS` and user role):
    - `Validate`
    - `Post`
    - `Reopen` (optional)

- **Data Load Controls**
  - Region Name: `Data Load` (Static Content).
  - Items:
    - `P20_FILE_BLOB` (File Browse).
    - `P20_FILE_FORMAT` (optional LOV for layout/format).
  - Button:
    - `Upload & Load` (Submit page with button name `UPLOAD_LOAD`).

- **Staging Lines – Interactive Grid**
  - Region Name: `GL Lines`.
  - Type: Interactive Grid.
  - Source: Table `gl_if_stg` with `WHERE batch_id = :P20_BATCH_ID`.
  - DML: Enable insert/update/delete.
    - PK column: `STG_ID` (use `SEQ_GL_IF_STG.NEXTVAL` on insert).
    - Hide `BATCH_ID` column; default value `:P20_BATCH_ID` on insert.
  - Suggested columns:
    - Editable: `LEDGER`, `ACCOUNT`, `COST_CENTER`, `PRODUCT`, `CURRENCY_CODE`, `DEBIT_AMT`, `CREDIT_AMT`, `EFFECTIVE_DATE`, `PERIOD_NAME`, `LINE_DESCRIPTION`.
    - Read-only (usually): `STATUS`, `ERROR_MSG`, `SOURCE_REFERENCE`.
  - Conditional formatting: highlight rows where `STATUS = 'ERROR'`.

#### 3.2.3 Processes / Logic

- **Before Header – Validate Batch ID**

  - Process Point: Before Header.
  - Purpose: Ensure `P20_BATCH_ID` is present and batch exists.

  ```plsql
  IF :P20_BATCH_ID IS NULL THEN
      apex_util.redirect_url('f?p=&APP_ID.:10:&SESSION.');
  END IF;
  ```

  Optional existence check:

  ```plsql
  DECLARE
      l_cnt NUMBER;
  BEGIN
      SELECT COUNT(*)
        INTO l_cnt
        FROM gl_if_batch
       WHERE batch_id = :P20_BATCH_ID;

      IF l_cnt = 0 THEN
          apex_error.add_error(
              p_message          => 'Batch not found.',
              p_display_location => apex_error.c_inline_in_notification
          );
      END IF;
  END;
  ```

- **After Submit – Upload & Load (button `UPLOAD_LOAD`)**

  - Process Point: After Submit.
  - Condition: When Button Pressed = `UPLOAD_LOAD`.
  - Type: PL/SQL Code (using `APEX_DATA_PARSER` as an example; adjust to your APEX version and file format).

  ```plsql
  DECLARE
      l_parser   apex_data_parser.t_parser;
      l_rows     apex_data_parser.t_rows;
      l_row      apex_data_parser.t_row;
  BEGIN
      IF :P20_FILE_BLOB IS NULL THEN
          apex_error.add_error(
              p_message          => 'Please choose a file to upload.',
              p_display_location => apex_error.c_inline_in_notification
          );
          RETURN;
      END IF;

      :P20_BATCH_STATUS := 'LOADING';

      l_parser := apex_data_parser.open_blob(
                      p_blob      => :P20_FILE_BLOB,
                      p_file_name => :P20_FILE_BLOB_NAME);

      LOOP
          apex_data_parser.fetch_rows(
              p_parser => l_parser,
              p_rows   => l_rows
          );

          EXIT WHEN l_rows.count = 0;

          FOR i IN 1 .. l_rows.count LOOP
              l_row := l_rows(i);

              INSERT INTO gl_if_stg (
                  stg_id,
                  batch_id,
                  ledger,
                  account,
                  cost_center,
                  product,
                  currency_code,
                  debit_amt,
                  credit_amt,
                  effective_date,
                  period_name,
                  line_description,
                  status,
                  created_by,
                  created_dt
              )
              VALUES (
                  seq_gl_if_stg.NEXTVAL,
                  :P20_BATCH_ID,
                  l_row.col001, -- map columns according to file layout
                  l_row.col002,
                  l_row.col003,
                  l_row.col004,
                  l_row.col005,
                  TO_NUMBER(l_row.col006),
                  TO_NUMBER(l_row.col007),
                  TO_DATE(l_row.col008, 'YYYY-MM-DD'),
                  l_row.col009,
                  l_row.col010,
                  'PENDING',
                  :APP_USER,
                  SYSDATE
              );
          END LOOP;
      END LOOP;

      apex_data_parser.close(l_parser);

      UPDATE gl_if_batch b
         SET record_count    = (SELECT COUNT(*)
                                  FROM gl_if_stg s
                                 WHERE s.batch_id = b.batch_id),
             status          = 'LOADED',
             last_updated_by = :APP_USER,
             last_updated_dt = SYSDATE
       WHERE b.batch_id = :P20_BATCH_ID;

  EXCEPTION
      WHEN OTHERS THEN
          apex_error.add_error(
              p_message          => 'Error loading file: ' || SQLERRM,
              p_display_location => apex_error.c_inline_in_notification
          );
          RAISE;
  END;
  ```

- **Button / Process – Validate (button `VALIDATE`)**

  - Process Point: After Submit.
  - Condition: When Button Pressed = `VALIDATE`.
  - Type: PL/SQL Code (or call a packaged procedure).

  ```plsql
  BEGIN
      -- Clear previous errors
      UPDATE gl_if_stg
         SET status    = 'PENDING',
             error_msg = NULL
       WHERE batch_id = :P20_BATCH_ID;

      -- Example rules
      UPDATE gl_if_stg
         SET status    = 'ERROR',
             error_msg = NVL(error_msg, '') || 'Account is required. '
       WHERE batch_id = :P20_BATCH_ID
         AND account IS NULL;

      UPDATE gl_if_stg
         SET status    = 'ERROR',
             error_msg = NVL(error_msg, '') || 'Debit or Credit amount is required. '
       WHERE batch_id = :P20_BATCH_ID
         AND NVL(debit_amt, 0) = 0
         AND NVL(credit_amt, 0) = 0;

      -- Compute error count and set batch status
      UPDATE gl_if_batch b
         SET error_count = (SELECT COUNT(*)
                              FROM gl_if_stg s
                             WHERE s.batch_id = b.batch_id
                               AND s.status = 'ERROR'),
             status = CASE
                        WHEN (SELECT COUNT(*)
                                FROM gl_if_stg s
                               WHERE s.batch_id = b.batch_id
                                 AND s.status = 'ERROR') > 0
                        THEN 'ERROR'
                        ELSE 'VALIDATED'
                      END,
             last_updated_by = :APP_USER,
             last_updated_dt = SYSDATE
       WHERE b.batch_id = :P20_BATCH_ID;
  END;
  ```

- **Button / Process – Post (button `POST`)**

  - Process Point: After Submit.
  - Condition: When Button Pressed = `POST`.
  - Type: PL/SQL Code (or calls into downstream GL interface package).

  ```plsql
  DECLARE
      l_error_count NUMBER;
  BEGIN
      SELECT error_count
        INTO l_error_count
        FROM gl_if_batch
       WHERE batch_id = :P20_BATCH_ID;

      IF l_error_count > 0 THEN
          apex_error.add_error(
              p_message          => 'Batch has error lines; cannot post.',
              p_display_location => apex_error.c_inline_in_notification
          );
          RETURN;
      END IF;

      -- Example: insert into downstream interface table (placeholder)
      INSERT INTO gl_interface_target (
          batch_id,
          ledger,
          account,
          cost_center,
          product,
          currency_code,
          amount,
          effective_date,
          period_name,
          line_description
      )
      SELECT
          s.batch_id,
          s.ledger,
          s.account,
          s.cost_center,
          s.product,
          s.currency_code,
          NVL(s.debit_amt, 0) - NVL(s.credit_amt, 0) AS amount,
          s.effective_date,
          s.period_name,
          s.line_description
        FROM gl_if_stg s
       WHERE s.batch_id = :P20_BATCH_ID
         AND NVL(s.status, 'READY') <> 'ERROR'; -- or restrict to STATUS = 'READY'

      UPDATE gl_if_batch
         SET status          = 'POSTED',
             last_updated_by = :APP_USER,
             last_updated_dt = SYSDATE
       WHERE batch_id = :P20_BATCH_ID;
  END;
  ```

---

## 4. Batch Lifecycle

- **NEW** – Batch created, no data or editable data.
- **LOADED** – Data loaded into staging.
- **VALIDATED** – All rows pass validation (or only allowed warnings).
- **ERROR** – One or more rows failed validation; user must correct and re-validate.
- **POSTED** – Data successfully sent to GL / downstream system (batch becomes read-only).

---

## 5. Security & Roles (Conceptual)

- **Interface Operator**
  - Can create batches, upload files, edit staging rows, and run validation.

- **GL Admin / Approver**
  - Can validate and post batches; may reopen or cancel batches.

- Use APEX Authorization Schemes tied to database roles/privileges to control access to pages and buttons.

---

## 6. Next Implementation Steps

1. Run the DDL for tables, sequences, and view in the APEX schema.
2. Create APEX Application f100 using these objects.
3. Build Page 10 (batch list & create form) and Page 20 (batch header, load controls, staging lines IG).
4. Implement validation and posting PL/SQL packages.
5. Add security (authorization schemes), error handling, and logging as needed.
