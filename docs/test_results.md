# Test evidence log

**Status: Snowflake execution pending.** The expected values below are calculated independently from synthetic fixtures. Local checks verify the included CSVs, change sequence and repository structure, not Snowflake SQL compilation or execution.

| SQL test | Expected success | Actual runtime status |
|---|---|---|
| dimensional model | 4 facts, 9 units, 3150; no duplicates/orphans | NOT RUN |
| SCD Type 2 | 3 versions; 1 current/business key; no overlap; historical facts valid | NOT RUN |
| data loading | 4 landing + staging lines; exact values match | NOT RUN |
| incremental MERGE | Day 4: 4150; Day 6: 3075; insert/update/delete and empty stream | NOT RUN |
| idempotency | Replayed batch preserves fact and staging rows, including fact surrogate keys | NOT RUN |
| failure recovery | Invalid dimension causes rollback; repaired input succeeds; cleanup completes | NOT RUN |
| reconciliation | Source, staging, facts and daily mart match; 4 lines, 10 units, 3075 | NOT RUN |

## Expected Day 6 final order lines

| Order / line | Date | Customer | Quantity | Unit price | Sales |
|---|---|---:|---:|---:|---:|
| 1001 / 1 | 2026-12-01 | 101 | 2 | 1000 | 2000 |
| 1001 / 2 | 2026-12-01 | 101 | 3 | 25 | 75 |
| 1004 / 1 | 2026-12-03 | 102 | 4 | 25 | 100 |
| 1005 / 1 | 2026-12-04 | 101 | 1 | 900 | 900 |

Expected customer regions: David's Dec 1 sales (2075) use Ontario; David's Dec 4 sales (900) use Quebec; Emma's Dec 3 sales (100) use Quebec. Daily mart: Dec 1 = 2075, Dec 3 = 100, Dec 4 = 900.

## Capture after execution

- Execution date / Snowflake region: pending
- Role and warehouse size: pending
- SQL test PASS/FAIL outputs and query IDs: pending
- Day 4 task graph status and query IDs: pending
- Negative test expected error observed: pending
- Benchmark results / actual credits: pending

Do not change a status to PASS without running the corresponding assertion. If a task or an optional external integration is skipped, record that explicitly. Do not publish an account identifier or sensitive details.

## Local package verification

- PASS — baseline and both CDC fixture calculations, including Day 6 replay and historical region totals.
- PASS — independently calculated one-million-row synthetic aggregate.
- PASS — original 01–05 scripts preserved byte-for-byte (filenames normalized).
- PASS — CSV structure, PNG validity, Markdown relative links and repository file counts.
- NOT RUN — Snowflake SQL compilation/execution, Task History, live performance and credit measurements.
