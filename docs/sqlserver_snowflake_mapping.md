# SQL Server DBA → Snowflake Data Engineer

| SQL Server background | Snowflake equivalent / distinction |
|---|---|
| Database and schema | Database and schema; use role-based grants across objects |
| SQL engine and buffer pool | Separate virtual warehouse compute, local cache and persisted result cache |
| Query execution plan | Query Profile and GET_QUERY_OPERATOR_STATS |
| Clustered/nonclustered indexes | Automatic micro-partition metadata and pruning; clustering keys are not ordinary B-tree indexes |
| Statistics and cardinality | Inspect scan/join statistics and row counts; optimizer and storage metadata are managed differently |
| SQL Agent | Tasks and task graphs; conditional execution based on stream data |
| SQL Server CDC | Standard streams capture net change records between offsets, with action/update metadata |
| SSIS / bulk import | Stages, file formats, COPY INTO; optional Snowpipe |
| Stored procedures and transactions | Snowflake Scripting procedures; scope transactions carefully, DDL commits separately |
| Primary/foreign keys | Standard table constraints are generally informational except enforced constraints such as NOT NULL; validate data explicitly |
| SCD patterns | SCD1 overwrite and SCD2 versioned dimensions with effective dates |
| Backup and recovery | Time Travel and Fail-safe according to edition/retention, not the same as SQL Server backup administration |
| Performance/resource governance | Warehouse resizing, auto-suspend, metering, resource monitors and workload isolation |

## Interview narrative

I bring more than eight years of DBA experience to data engineering. In this self-directed lab I applied dimensional modeling and transactional data-quality principles to a Snowflake architecture: stage files, incrementally merge Stream changes, resolve historical customer dimensions, and reconcile sales facts with reporting marts. I designed a controlled experiment for scan pruning and cache behavior; I will use observed Query History measurements rather than assume performance gains.

Resume bullet (use as a learning project, not production employment):

- Developed a Snowflake sales warehouse portfolio lab featuring CSV/Parquet loading, star-schema modeling, SCD Type 2 history, transactional Stream-based CDC, Tasks, SQL validation, and a one-million-row synthetic benchmark dataset.

After live validation, add observed test and performance results with appropriate context; do not claim a measured improvement until it has been reproducibly recorded.
