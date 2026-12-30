# Setup and execution guide

## Prerequisites

- Snowflake practice account with Snowsight. Use an authorized role with CREATE DATABASE, CREATE WAREHOUSE (or pre-created dedicated equivalents), schema object creation and warehouse USAGE/OPERATE as required.
- Day 4 user-managed task owner needs the account-level EXECUTE TASK privilege and warehouse USAGE. Ask an administrator to grant the least privileges needed. Do not run as account admin by default or grant privileges to PUBLIC.
- Allow compute charges. The scripts use WEEK17_WH (X-Small with 60-second auto-suspend) and WEEK17_SALES_DW. Use a fresh isolated environment, not an existing shared database of the same name.
- Keep AUTOCOMMIT enabled for normal worksheet statements. Run each script in a single session; temporary tables and query ID variables are session-scoped.

## 1. Set up and run

In Snowsight, create a SQL worksheet and paste the contents of each file. Execute named sections in order; stop at unexpected errors. Do not ignore failed validation. Optional administrator/cloud exercises are commented out.

| Script | Run instructions | Expected evidence |
|---|---|---|
| 01 | Run all sections. Auto-resume will restart the warehouse for the next script. | 4 order lines, 9 units, 3150 revenue; zero duplicate or orphan facts. |
| 02 | Run in one session. Rerun once to inspect stable SCD counts. | 2 current-only rows, 3 historical rows, 4 historical facts. |
| 03 | Run initial creation and fixture unload once. Repeat only the load statements (without overwriting staged files) for COPY deduplication. | Four order rows; bad-file validation returns errors without inserting. Parquet round trip matches baseline. |
| 04 | Run sections 1–5; optional negative CALL in section 5 raises the expected exception. Run the repair statements. Run section 6, stopping after EXECUTE TASK. | 4125 revenue after first batch. |
| 04 continued | Wait in Snowsight Task History until both DAY4_MERGE_TASK and DAY4_REPORT_TASK succeed for the manual graph run. Then run sections 7–8. | 4150 revenue and 10 units; no differences; tasks suspended. |
| 05 | Run sections in one session so query IDs are available. If operator statistics are unavailable, inspect Query Profile manually with your own query IDs. | 1M rows, 3M units, 180.5M revenue; collect actual metrics. |
| 06 | Run all sections in one session. Day 4 must be finalized; Day 6 initially snapshots its staging data. | 3075 revenue, 10 units, 4 lines across all layers; no pending stream changes. |

The initial Day 3 and Day 6 paths create synthetic staged files with SQL, so local file upload is optional. To use bundled CSVs directly instead, create the stage/file format from Day 3, upload the CSV files to matching stage prefixes using Snowsight's stage file interface (or an authorized CLI with PUT), then skip the corresponding fixture-unload statements. Prefixes under RAW.DAY3_SALES_STAGE:

| Local file | Stage prefix |
|---|---|
| customers.csv | customers/ |
| products.csv | products/ |
| stores.csv | stores/ |
| orders.csv | orders/ |
| orders_day6_delta.csv | day6/ |

Use uncompressed CSV with headers matching the fixture. Do not both upload and generate the same files.

## 2. Validate the project

After Day 6, execute the seven test scripts in this order, each in a fresh or current worksheet (keep each file's statements in one session):

1. test_dimensional_model.sql
2. test_scd_type2.sql
3. test_data_loading.sql
4. test_incremental_merge.sql
5. test_idempotency.sql
6. test_failure_recovery.sql
7. test_data_reconciliation.sql

Each assertion block raises a named exception on failure. The recovery test temporarily inserts a reserved order with an unknown customer, expects the atomic refresh to fail, verifies unchanged targets and an unconsumed stream, repairs the customer, processes it, deletes the test order, and reconciles. No tasks should be running concurrently. If a failure interrupts the negative test, inspect the reserved order 99999; after diagnosis delete it from RAW.DAY6_ORDERS and call STAGING.DAY6_REFRESH(), then reconcile.

## 3. Troubleshooting

- **Day 4 task insufficient privilege:** check owner role, EXECUTE TASK, warehouse USAGE and graph ownership. If you cannot get task privileges, call STAGING.DAY4_APPLY_CHANGES() manually after applying the section 6 quantity update. Record task execution as NOT RUN; do not claim the automated graph passed.
- **Day 4 graph asynchronous:** do not proceed until history confirms completion. If manual fallback was necessary, reconcile the expected 4150 total and note the graph evidence is missing.
- **COPY duplicate rows on rerun:** inspect COPY history. Rewriting the same file can alter file metadata, so do not rerun the fixture unload before a deduplication test. Use a fresh lab if needed.
- **Stage loading failure:** LIST the stage; check filenames, header, column count, CSV date format, and validation results.
- **Missing or ambiguous dimensions:** inspect historical validity windows and natural keys. Stop the pipeline rather than silently dropping rows.
- **Stream staleness:** SHOW STREAMS; monitor STALE_AFTER. Rebuild from a reconciled snapshot when the retained change history can no longer be consumed.
- **Day 6 rerun:** same fixture is designed to be idempotent. Do not rerun the destructive Day 4 initialization while retaining an unrelated prior Day 6 snapshot.
- **Snowflake version/role differences:** read the current SQL reference and adjust authorized optional sections; SQL has not been submitted to a live account by the package authoring environment.

## 4. Record evidence

Populate benchmark CSVs with actual query IDs and history fields. Update test_results.md from observed output. Replace the four labeled placeholder PNGs: Query Profile operator view, pruning comparison, Task History, and reconciliation output. Mask account identifiers, private data and secrets.

## 5. Cost and cleanup

Keep root/child tasks suspended when not practicing. Verify no running tasks/queries before suspending the dedicated warehouse. Do not resume recurring tasks merely to collect screenshots. Snowpipe and automatic clustering can consume serverless credits independently of the warehouse.

Optional cleanup of the entire dedicated lab, **only if you own these objects, have archived evidence and no other users depend on them**:

```sql
ALTER TASK WEEK17_SALES_DW.STAGING.DAY4_MERGE_TASK SUSPEND;
ALTER TASK WEEK17_SALES_DW.STAGING.DAY4_REPORT_TASK SUSPEND;
ALTER WAREHOUSE WEEK17_WH SUSPEND;
-- Destructive, explicitly opt in:
-- DROP DATABASE WEEK17_SALES_DW;
-- DROP WAREHOUSE WEEK17_WH;
```

Removing the database removes the lab tables, stream offsets, stage files, tasks and audit history. Do not run destructive cleanup on shared assets.
