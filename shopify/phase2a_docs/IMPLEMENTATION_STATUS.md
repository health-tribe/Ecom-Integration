# Implementation status
|Item|Status|
|---|---|
|2A.0 source compatibility review|Complete, archive hashes verified|
|2A.1 lifecycle|Candidate implemented; local tests pass|
|2A.2 catalogue|Candidate implemented; mocked provider tests pass|
|2A.3 SKU mappings|Candidate implemented; local tests pass|
|2A.4 warehouse mappings|Candidate implemented; local tests pass|
|2A.5 regression|122 available tests passed; full Mac run pending|
|Backend wiring and actual Postgres migration|Not done by design|
|Live Shopify read-only acceptance|Not run|
|2B / 2C|Not started|

No production release claim. No real customer data or live financial execution. Next gate: apply installer and run explicit allowlist on Mac, then inspect output and close remaining gaps.
