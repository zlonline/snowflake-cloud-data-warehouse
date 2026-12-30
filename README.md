# Snowflake Modern Data Platform

A hands-on data engineering portfolio project demonstrating a retail sales warehouse: file ingestion, dimensional modeling, historical dimensions, incremental processing, orchestration, validation, and warehouse performance analysis.

**Project status:** implementation and local fixture checks complete; Snowflake execution and live benchmark evidence pending. This is a self-directed learning project using synthetic records, not a production deployment.

![End-to-end architecture](architecture/end_to_end_architecture.png)

## Business problem

A retailer needs a consistent sales reporting layer that supports order-line detail, product and store analysis, and historical customer regions. Daily inserts, updates, and deletes must be captured without duplicating facts; bad input must be recoverable without losing pending changes.

## Technology and design

| Layer | Implementation |
|---|---|
| Ingestion | CSV, named internal stage, file formats, COPY INTO, validation mode, Parquet round trip |
| Processing | RAW and STAGING schemas; business-key MERGE; standard and append-only streams |
| Warehouse | Star schema, surrogate keys, one fact per order line, SCD Type 1 and Type 2 |
| Reporting | Reusable daily, monthly, customer and product mart views |
| Orchestration | Day 4 root/child task graph, conditional trigger, audit; Day 6 synchronous transactional refresh |
| Reliability | Data quality checks, stream offset rollback, replay tests, source-to-mart reconciliation |
| Performance | 1 million deterministic synthetic rows, Query Profile, micro-partition pruning, cache experiments, credits |
| Future integration | Optional ADLS external stage and Snowpipe templates; dbt, Airflow, CI/CD backlog |

### Star schema and historical dimensions

![Star schema](architecture/star_schema.png)

Fact grain: `(order_id, line_id)`. Customer, product, store and date surrogate keys resolve at fact load. The SCD2 lookup uses the half-open interval `start_date <= order_date < end_date` (NULL end date is open). The customer attribute change is effective 2026-12-02; older sales retain their original region.

![SCD type 2](architecture/scd_type2_diagram.png)

### Incremental processing

![Streams and tasks](architecture/streams_tasks_workflow.png)

The Day 4 lab demonstrates standard Stream CDC and task dependency scheduling. The Day 6 integrated lab starts from the validated Day 4 snapshot, ingests a second CSV delta, resolves changes by business key, and reconciles the historical fact and mart in one transaction. A failed dimension lookup rolls back both target DML and stream consumption. The fact refresh scans the small staging snapshot; it is not advertised as a large-scale incremental fact implementation.

## Quick start

Use a dedicated Snowflake practice account/role with permission to create the database and warehouse. Run scripts section by section in Snowsight; see [Setup guide](docs/setup_guide.md). No local CLI or Python is needed for the core SQL lab.

| Step | Script | Purpose |
|---|---|---|
| 1 | [01](sql/01_data_warehouse_dimensional_model.sql) | Seed source and star schema |
| 2 | [02](sql/02_scd_dimensional_model_data_mart.sql) | SCD1/SCD2 and data marts |
| 3 | [03](sql/03_snowflake_architecture_data_loading.sql) | Stage, CSV/Parquet COPY and validation |
| 4 | [04](sql/04_snowflake_streams_tasks_incremental.sql) | CDC MERGE and root/child task graph |
| 5 | [05](sql/05_snowflake_performance_cost_optimization.sql) | Query Profile, pruning, cache and cost |
| 6 | [06](sql/06_end_to_end_validation.sql) | Integrated delta, historical fact and audit |
| 7 | [tests](tests/) | SQL assertions, replay, failure/recovery and reconciliation |

**Important:** Day 4 has an asynchronous task. Wait for both task runs to succeed before reconciliation or continuing to Day 6. Day 4 resets its isolated lab objects on rerun. Do not run the whole repository blindly against a shared database.

## Expected fixture results

These are deterministic calculations from the included synthetic CSVs and SQL change scenarios, not observed Snowflake execution results.

| Stage | Order lines | Units | Revenue (fixture currency units) |
|---|---:|---:|---:|
| Day 1/2/3 baseline | 4 | 9 | 3,150.00 |
| Day 4 first CDC batch | 4 | 9 | 4,125.00 |
| Day 4 after child task report | 4 | 10 | 4,150.00 |
| Day 6 final raw/staging/fact/mart | 4 | 10 | 3,075.00 |
| Day 5 synthetic benchmark dataset (separate) | 1,000,000 | 3,000,000 | 180,500,000.00 |

For actual evidence, use [test results](docs/test_results.md), [performance methodology](docs/performance_optimization.md), the CSV measurement templates in `benchmarks/`, and replace the screenshot placeholders in `screenshots/`.

## Engineering trade-offs

- Standard-table primary/foreign/unique keys are largely metadata, so explicitly validate uniqueness and dimension matches.
- Stream CDC is net change tracking, not an immutable log of every intermediate source event. A single consumer and serialized writes are assumed in this lab.
- File load history reduces duplicate loads; business-key MERGE and reconciliation provide separate protections.
- SCD2 history is day-grain and forward-only. Late historical corrections and multiple changes on one date are out of scope.
- Separate compute and storage; right-size the warehouse, avoid unnecessary schedules, enable auto-suspend/auto-resume, and compare measured elapsed time with credits rather than assuming a larger warehouse is cheaper.
- Optional Snowpipe/ADLS snippets are templates and are not needed to run the internal-stage exercise.

## Repository guide

- `architecture/`: five architecture diagrams.
- `sql/`: six ordered learning and integration scripts.
- `sample_data/`: baseline CSVs and deterministic Day 6 delta.
- `tests/`: seven executable Snowflake SQL test scripts.
- `benchmarks/`: measurement templates (blank pending actual execution).
- `screenshots/`: labeled capture placeholders, not actual Snowsight screenshots.
- `docs/`: setup, evidence log, performance plan, DBA skills mapping, and backlog.

## DBA-to-data-engineering perspective

This project builds on relational modeling, SQL performance tuning, transaction handling, data integrity, and troubleshooting. See [SQL Server to Snowflake skills mapping](docs/sqlserver_snowflake_mapping.md) for differences in compute, physical storage, constraints, CDC and operations.

## Further reading

- [Snowflake Streams](https://docs.snowflake.com/en/user-guide/streams-intro)
- [Streams and Tasks](https://docs.snowflake.com/en/user-guide/data-pipelines-intro)
- [Task troubleshooting](https://docs.snowflake.com/en/user-guide/tasks-ts)
- [Snowflake COPY INTO table](https://docs.snowflake.com/en/sql-reference/sql/copy-into-table)
- [GET_QUERY_OPERATOR_STATS](https://docs.snowflake.com/en/sql-reference/functions/get_query_operator_stats)

## Portfolio statement

Designed a Snowflake sales warehouse lab with star-schema analytics and SCD Type 2 customer history, staged CSV ingestion, transactional stream-based CDC, task orchestration, explicit data quality tests, and a reproducible performance experiment. Cloud execution evidence should be attached before claiming measured performance improvements or passed Snowflake tests.

