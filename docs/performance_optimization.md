# Performance and cost methodology

## Controlled experiment

Day 5 creates two transient tables with identical 1,000,000 synthetic records: date-ordered and hash-mixed. CTAS ordering encourages a different layout but does not guarantee physical micro-partition distribution. Generate the tables once, use the same warehouse and avoid concurrent queries. Compare result accuracy before performance. Record actual query IDs, warehouse size, elapsed/ execution time (milliseconds), scanned bytes, partitions, cache fraction and spill.

| Experiment | Compare | What to inspect |
|---|---|---|
| Date filtering | full scan vs selective date range | scan fraction, bytes, elapsed time; different result sets |
| Layout | ordered vs mixed, same predicate | identical sum; partitions scanned/total |
| JOIN | dimension joins and aggregation | join operators, skew/cardinality, local/remote spill |
| Result cache | identical queries, result reuse enabled | Query History/Profile; reuse is conditional |
| Local warehouse cache | two identical queries, result reuse disabled | fraction scanned from cache; first run may already be warm |
| Resize (optional) | X-Small vs Small, same workload/cache conditions | execution time, queueing, measured or estimated credits |

Run several trials in alternating order where feasible; compare medians. Do not report speedups from one uncontrolled timing. A small dataset or entirely cached result may not show meaningful scaling. Examples and optional account-level queries are in script 05.

## Record metrics

Fill `benchmarks/snowflake_performance_benchmark.csv` using actual Query History data. Keep the status as NOT_RUN until captured; leave missing values blank rather than substituting zero. `percentage_scanned_from_cache` is a fraction; compute pruning as 100 × partitions_scanned / partitions_total if total is nonzero. Record queries that reused persisted results separately from scans.

For a cost comparison, fill `benchmarks/warehouse_cost_comparison.csv`. Estimate compute credits from isolated warehouse active seconds × nominal credits/hour ÷ 3600, with a minimum of 60 billed seconds for each start. Multiple queries sharing one running period must not each be billed as a fresh start. Prefer actual metering, which has reporting delays and includes shared compute/idle time. Query attribution is not total warehouse billing.

For example, a single isolated fresh X-Small run active for 30 seconds has a 60-second minimum, estimated 1 × 60/3600 ≈ 0.0167 compute credits. This is an illustrative calculation, not a measured project cost. Actual rates depend on warehouse type, configuration, contract and region. Currency cost = credits × contract price per credit; storage, cloud services and serverless services may add charges. No actual dollar rate is assumed.

## Optimization checklist

- Filter on selective date ranges using compatible data types; compare micro-partition scans.
- Inspect join cardinality before adding compute; avoid unintentional many-to-many joins.
- Select needed columns; avoid unnecessarily large intermediate results.
- Recognize persistent result caching versus local cache; disabling one does not disable the other.
- Set reasonable auto-suspend and avoid unnecessary recurring tasks.
- Scale up only when actual workload benefits; scale out primarily to improve concurrency where supported.
- Evaluate clustering benefits against maintenance credits before enabling it.
- Monitor query history, warehouse metering, task failures and serverless charges.

No measured speedup or cost saving has been published.
