---
Status: In review
Owner: Priya Raman
Updated: 9 December 2026
Target: 26 February 2027
---

# Move search out of the main database

Search runs on the same Postgres server as checkout. When people search, their queries compete with orders for memory and disk. On 3 November that cost us **41 minutes of failed checkouts**. This plan moves search to its own service *without changing the results people see*.

Read the [incident review](incidents/2026-11-03.md) first if you missed it. ~~We planned to use Elasticsearch.~~ We chose Typesense, because one person can run it.

## What changes

The shop stops querying the `products` table directly. It calls a small service, `search-api`, that reads from its own index.

- A worker copies product changes to the index.
  - Price and stock changes arrive within 5 seconds.
  - Everything else arrives within a minute.
- If the index is down, the shop shows categories instead of an error.

> [!NOTE]
> The public API keeps the same URLs and response format, so the mobile apps don’t need an update.

![The shop asks search-api, which reads the index. A worker keeps the index up to date.](search-path.svg)

### Rollout order

1. Fill the index from last night’s backup.
2. Send live queries to both systems and compare the answers.
   1. Start with 1% of traffic.
   2. Go to 100% after two quiet days.
3. Switch reads to the new service, one country at a time.

> [!IMPORTANT]
> Switch on a Tuesday or Wednesday morning. The people who can undo it must be at work.

> We don’t need clever search. We need search that can fail without taking checkout down with it.

### Before we start

- [x] Agree on the monthly cost with finance
- [x] Load-test the index with 2 million products
- [ ] Write the undo steps in the [on-call guide](on-call.md)
- [ ] Tell the support team what customers might notice

> [!WARNING]
> During the first copy, the main database does about 15% more reads. Don’t run it on a sale day.

## Run it on your Mac

You need Docker and about 4 GB of free memory. The first start takes a few minutes, because it loads a sample catalog.

```bash
git clone git@github.com:northwind/search-api.git
cd search-api
docker compose up --detach

./bin/fill-index --source sample-catalog.json --batch-size 500
curl "localhost:8108/search?q=rain+jacket&limit=5"
```

> [!TIP]
> Add `--dry-run` to see what `fill-index` would write without changing anything.

#### Settings

Set these in `.env`. The defaults are safe for local work.

| Setting | Default | Maximum | What it does |
| :-- | --: | --: | :-- |
| `BATCH_SIZE` | 500 | 5,000 | Products sent to the index in one request. |
| `COPY_DELAY` | 2 s | 60 s | How long the worker waits to group changes to the same product. A longer delay means fewer writes, but prices in search results stay old for longer. |
| `TIMEOUT` | 300 ms | 2,000 ms | When to give up and show categories. |
| `REPLICAS` | 1 | 12 | Copies of the index. |

##### When the worker stops

The shop keeps answering from the last good index. You get an alert after 10 minutes. Restart the worker, and it continues from the last change it saved.

> [!CAUTION]
> Don’t delete the `products_live` index to fix a stuck worker. Search stays empty until a full copy ends, which takes about 3 hours.

###### Log files

Logs stay on the server for 14 days, then move to storage.

---

Questions? Ask in **#search-move**, or add a comment to this file before 19 December.
