# Auto Repair Shop Database (PostgreSQL)

🌐 **English** | [فارسی](README.fa.md)

A relational database for managing an auto repair shop: customers, vehicles, parts inventory, repair orders, invoices and payments. Business rules are enforced inside the database itself through constraints, **triggers** and **views**.

## Features

- **Strict data integrity** with `PRIMARY KEY`, `FOREIGN KEY`, `UNIQUE`, `NOT NULL` and `CHECK` constraints:
  - Mobile numbers must match `09XXXXXXXXX`; plates must match `IR 11A111`.
  - Model year between 1980 and 2035; prices, amounts and quantities must be positive.
  - Order status is `OPEN`/`CLOSED` and must be consistent with `closed_at`.
  - Invoice status: `UNPAID`/`PARTIAL`/`PAID`; payment method: `CARD`/`CASH`/`TRANSFER`.
  - `ON DELETE RESTRICT` protects customers/vehicles/parts that are still referenced; `ON DELETE CASCADE` removes payments together with their invoice.
- **Triggers (PL/pgSQL)**
  | Trigger | What it does |
  |---|---|
  | `trg_manage_stock` | Decreases part stock when a repair order is created (rejects it if stock is insufficient) and restores stock when an order is deleted |
  | `trg_calculate_invoice` | Computes the invoice total automatically (`labor_cost + part_qty × unit_price`) and blocks manual edits of `total_amount` |
  | `trg_process_payment` | Rejects payments on settled invoices or above the invoice total, and automatically switches the invoice to `PARTIAL` / `PAID` |
- **Views**: `Invoice_Summary` (invoice + customer + plate + status) and `Critical_Parts` (parts with stock below 3).
- **Seed data** (10 customers, 10 vehicles, 10 parts, 10 orders, 8 invoices, 7 payments) and **9 analytical queries** plus **negative tests** that are expected to fail.

## Schema

```
Customer 1───* Vehicle 1───* Repair_Order *───1 Part
                                  │ 1
                                  │ 1
                               Invoice 1───* Payment
```

| Table | Purpose |
|---|---|
| `Customer` | Customer name, phone, unique email |
| `Vehicle` | VIN, plate, brand, model, year, owner |
| `Part` | Warehouse parts with unit price and stock |
| `Repair_Order` | A repair job for a vehicle (labor cost, optional part + quantity) |
| `Invoice` | One invoice per repair order |
| `Payment` | Partial or full payments of an invoice |

## Getting started

Requires **PostgreSQL** (the scripts use `SIMILAR TO` and PL/pgSQL).

```bash
createdb repair_shop
psql -d repair_shop -f sql/01_schema_triggers_seed.sql
psql -d repair_shop -f sql/02_queries_and_tests.sql
```

> The last statements in `02_queries_and_tests.sql` under *FAIL EXPECTED* intentionally violate constraints — a database error there means the design works. Run the script in a client that continues after errors (or run those statements one by one).

## Repository layout

```
sql/
├── 01_schema_triggers_seed.sql   # tables, triggers, views, seed data
└── 02_queries_and_tests.sql      # reports, constraint tests, view checks
```

## Sample queries

Repair history of a customer, total confirmed revenue, most consumed part, list of debtors with remaining debt, vehicles with no repairs, total cost of a vehicle, VIP customers (more than 2 orders), average labor cost of closed orders, and stagnant inventory.

## Notes

SQL comments and trigger error messages are written in Persian.

## License

MIT — see [LICENSE](LICENSE).
