# Future enhancements

Prioritized backlog for the remainder of the Cloud Data Engineering learning roadmap.

| Priority | Enhancement | Acceptance criteria |
|---|---|---|
| 1 | Live Snowflake evidence | Run ordered scripts and tests; record query IDs, actual benchmark results, task graph and screenshots |
| 2 | dbt (Week 18) | Staging models, facts/dimensions, sources, incremental models, tests and generated lineage |
| 3 | Airflow (Week 19) | DAG orchestrates loads, transformations and validation; retries, dependency handling and notifications |
| 4 | CI/CD (Week 20) | SQL linting, automated tests in disposable environment, secret management, dev/test/prod separation |
| 5 | Azure integration | ADLS external stage and optional Snowpipe with managed storage integration and event delivery; secure configuration |
| 6 | Scalable CDC | Immutable event IDs and sequence ordering, deduplication, late events, tombstones, stream staleness recovery |
| 7 | SCD2 production design | Timestamp-grain effective time, overlap prevention, interval splitting for late corrections, concurrency-safe loads |
| 8 | Operational observability | Persist batch IDs, failure run logs outside rolled-back transactions, alerting, lineage and cost dashboards |
| 9 | Fact processing | Incremental fact merges by affected key, dimension changes propagated intentionally, incremental aggregated models |
| 10 | End-to-end capstone | Integrate the existing Azure Data Factory, ADLS, Databricks/Delta Lake and Snowflake portfolio projects using clear architecture and measured evidence |

This project remains a focused, reproducible Snowflake lab. External stages and Snowpipe are optional templates, while dbt, Airflow and CI/CD are intentionally future work.
