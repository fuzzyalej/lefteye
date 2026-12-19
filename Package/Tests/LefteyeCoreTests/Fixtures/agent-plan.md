---
title: "Café Sync: Implementation Plan ☕️"
status: draft
owner: Zoë
tags: [sync, offline]
---

# Café Sync Implementation Plan

> **For agentic workers:** Implement this plan task by task. Steps use
> checkbox (`- [ ]`) syntax for tracking. Stop and ask when a step is
> unclear.

**Goal:** Let baristas take orders without a connection, and send them
when the connection comes back, without losing or duplicating any. 🚀

**Architecture:** `OrderStore` writes every order to disk first. `SyncQueue`
reads unsent orders and posts them in order. The server ignores an order
ID it has already seen, so a retry is always safe.

**Spec:** [docs/specs/café-sync.md](docs/specs/café-sync.md), see also
[the API notes][api].

## Global constraints

- Swift 6 language mode with strict concurrency.
- No new dependencies. If you think you need one, stop and say why before
  you add it.
- Prices are integers in øre, never floating point.
- Every date is ISO 8601 in UTC, for example `2026-12-17T16:24:00Z`.

> [!IMPORTANT]
> Never delete an order from disk before the server confirms it.
>
> - A `200` confirms it.
> - A `409` also confirms it, because the server already has the order.
>
> ```http
> HTTP/1.1 409 Conflict
> ```

## File structure

```text
Sources/CafeSync/
  Order.swift          order and line items
  OrderStore.swift     append-only file, one JSON object per line
  SyncQueue.swift      retry and backoff
Tests/CafeSyncTests/
  OrderStoreTests.swift
```

---

### Task 1: Store orders on disk

**Files:** Create `Order.swift` and `OrderStore.swift`. Test:
`OrderStoreTests.swift`.

- [x] **Step 1: Write a failing test.** Cover a name with an accent and an
  emoji, because earlier versions cut those in half:

  ```swift
  @Test func keepsNames() throws {
      let store = try OrderStore(directory: .temporaryDirectory)
      try store.append(Order(name: "Åse 👩‍🍳", items: []))

      #expect(try store.orders().map(\.name) == ["Åse 👩‍🍳"])
  }
  ```

- [x] **Step 2: Run it.** Expected: FAIL, `cannot find 'OrderStore'`.

  ```sh
  swift test --filter OrderStore
  ```

- [ ] **Step 3: Implement.** Append one line per order and call
  `synchronize()` before returning.
- [ ] **Step 4: Run it again.** Expected: PASS.
- [ ] **Step 5: Commit** `feat: store orders on disk`.

> [!warning]
> `FileHandle.write(_:)` raises an Objective-C exception when the disk is
> full. Use `write(contentsOf:)`, which throws.

### Task 2: Send orders

1. Read unsent orders.
2. Post each order:
   - On success, mark it as sent.
   - On failure, wait and try again:

     | Attempt | Delay |
     |--------:|-------|
     | 1 | 1 s |
     | 2 | 5 s |
     | 3 or more | 30 s |

3. Stop when the queue is empty.

![Queue states](images/queue-états.png)

<details>
<summary>Why not send in parallel?</summary>

The kitchen prints orders as they arrive, so order matters.

</details>

<!-- TODO: confirm the 30 s delay
     with the kitchen team -->

Open questions
--------------

* Does the till clock drift? Søren measured 2 s per day.
* What happens to an order that the server rejects with `422`? Today it
  blocks the queue. ⚠️

    curl -X POST https://api.example.com/orders

> [!TIP]
> Run `cafe-sync --dry-run` to print the queue without sending it.

[api]: https://example.com/api "API notes"
[clock]: https://example.com/clock
  'Clock drift measurements'
