# Rule registry (standalone 0.3.0 candidate)

| Rule | Eligibility | Due / expiry | Priority |
|---|---|---|---|
| Cart | Fresh nonempty cart, known revision, no checkout, payment none, support clear | 2/24/72h, next window or final +24h | 70 |
| Checkout | Fresh incomplete checkout, payment none, support clear | 1/24h, bounded by checkout expiry; early reminder for short sessions | 80 |
| Payment | Explicit pending or failed attempt | On observation, snapshot TTL | 100 |
| Health comeback | Meaningful health anchor | 2/4/7/14/30 calendar days, preferred hour | 55 |
| Onboarding | Explicit incomplete | 2/24h | 78 |
| First activity | Onboarding complete, no health activity observed | 1–4 days | 72 |
| Meal | Explicit due | Preferred hour, day end | 60 |
| Steps | Current local day, 80–99% of target | Preferred hour, day end | 63 |
| Challenge start | Explicit not started | +24h | 75 |
| Challenge deadline | Active challenge | Last 24h | 85 |
| Streak | Explicit deadline | Last 4h | 90 |
| Repair | Explicit eligibility | 6h | 82 |
| Reward | Explicit eligibility and stable ID | 12h | 65 |
| Milestone | Confirmed event | 2 days | 40 |
| Recap | Sunday, recent activity | Evening | 35 |

Global: 2/day, 1 commerce/day, 4h gap, 21–08 quiet, 7-day normal horizon and 37-day comeback horizon. App-only comeback uses last open anchor, priority 54; health comeback and app comeback do not run concurrently. Payment messages are optional recovery, not transactional receipts. No automatic retries or discounts. All policies are starting defaults, not empirically validated.
