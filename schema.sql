/* Honey Mix Murabba: database schema (SQLite)
   Dates use Pakistan time: date('now', '+5 hours') = Asia/Karachi (no DST). */

PRAGMA foreign_keys = ON;

/* 1. USERS AND ROLES
   admin   (hakeemmushtaq): everything, sees total balance
   user    (awais)        : send parcels, receive/return, expenses, production
   viewer  (general)      : read only: today's parcels, production, stock
   Passwords are stored hashed (bcrypt); the app seeds them on first run. */
CREATE TABLE users (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    username      TEXT NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    role          TEXT NOT NULL CHECK (role IN ('admin', 'user', 'viewer')),
    created_at    TEXT NOT NULL DEFAULT (datetime('now', '+5 hours'))
);

/* 2. INGREDIENTS (raw items, also sellable on their own, e.g. 1 kg Bahi) */
CREATE TABLE ingredients (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,
    name      TEXT NOT NULL UNIQUE,
    kind      TEXT NOT NULL DEFAULT 'base' CHECK (kind IN ('base', 'topping')),
    unit      TEXT NOT NULL DEFAULT 'kg',
    is_active INTEGER NOT NULL DEFAULT 1
);

INSERT INTO ingredients (name, kind) VALUES
    ('Saib',     'base'),
    ('Bahi',     'base'),
    ('Harir',    'base'),
    ('Gagor',    'base'),
    ('Amla',     'base'),
    ('Honey',    'base'),
    ('Badam',    'topping'),
    ('Kishmish', 'topping');

/* 3. PACK TYPES for Mix Murabba */
CREATE TABLE pack_types (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,
    name      TEXT NOT NULL UNIQUE,
    weight_kg REAL NOT NULL CHECK (weight_kg > 0)
);

INSERT INTO pack_types (name, weight_kg) VALUES
    ('Dabi 1/2 kg', 0.5),
    ('Dabi 1 Pao',  0.25);

/* 4. MIX MURABBA NEW PRODUCTION (tab: "Mix Murabba New Production")
   One batch = ingredients used (kg) + packs made from it. */
CREATE TABLE productions (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    production_date TEXT NOT NULL DEFAULT (date('now', '+5 hours')),
    notes           TEXT,
    created_by      INTEGER NOT NULL REFERENCES users(id),
    created_at      TEXT NOT NULL DEFAULT (datetime('now', '+5 hours'))
);

CREATE TABLE production_ingredients (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    production_id INTEGER NOT NULL REFERENCES productions(id) ON DELETE CASCADE,
    ingredient_id INTEGER NOT NULL REFERENCES ingredients(id),
    quantity_kg   REAL NOT NULL CHECK (quantity_kg > 0),
    UNIQUE (production_id, ingredient_id)
);

CREATE TABLE production_outputs (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    production_id INTEGER NOT NULL REFERENCES productions(id) ON DELETE CASCADE,
    pack_type_id  INTEGER NOT NULL REFERENCES pack_types(id),
    packs_made    INTEGER NOT NULL CHECK (packs_made > 0),
    UNIQUE (production_id, pack_type_id)
);

/* 5. SEND PARCEL (tab: "Send Parcel")
   A parcel can be saved with only ONE box filled; the rest are filled later.
   Once a box is filled, a normal user cannot change it (only admin can correct it).
   A saved parcel can never be deleted (trigger below).
   Status flow: in_process -> delivered | returned
   net_amount = received_amount - delivery_charge (returned: 0 - delivery_charge) */
CREATE TABLE parcels (
    id                INTEGER PRIMARY KEY AUTOINCREMENT,
    sent_date         TEXT NOT NULL DEFAULT (date('now', '+5 hours')),
    parcel_no         TEXT UNIQUE,            /* courier number, can be added later */
    customer_name     TEXT,
    city              TEXT,
    phone             TEXT,
    total_price       REAL CHECK (total_price >= 0),
    delivery_charge   REAL CHECK (delivery_charge >= 0),
    status            TEXT NOT NULL DEFAULT 'in_process'
                      CHECK (status IN ('in_process', 'delivered', 'returned')),
    received_amount   REAL NOT NULL DEFAULT 0 CHECK (received_amount >= 0),
    net_amount        REAL GENERATED ALWAYS AS (received_amount - COALESCE(delivery_charge, 0)) VIRTUAL,
    status_updated_at TEXT,
    status_updated_by INTEGER REFERENCES users(id),
    created_by        INTEGER NOT NULL REFERENCES users(id),
    created_at        TEXT NOT NULL DEFAULT (datetime('now', '+5 hours')),
    CHECK (status <> 'returned' OR received_amount = 0),
    /* at least one box must be filled */
    CHECK (parcel_no IS NOT NULL OR customer_name IS NOT NULL OR city IS NOT NULL
           OR phone IS NOT NULL OR total_price IS NOT NULL OR delivery_charge IS NOT NULL)
);

/* Saved parcels can never be deleted */
CREATE TRIGGER parcels_no_delete BEFORE DELETE ON parcels
BEGIN
    SELECT RAISE(ABORT, 'A saved parcel cannot be deleted');
END;

CREATE INDEX idx_parcels_date   ON parcels(sent_date);
CREATE INDEX idx_parcels_name   ON parcels(customer_name);
CREATE INDEX idx_parcels_status ON parcels(status);
CREATE INDEX idx_parcels_no     ON parcels(parcel_no);

/* Lines inside a parcel. Three kinds:
   ingredient : loose item, e.g. 1 kg Bahi          -> ingredient_id + quantity (kg)
   mix_stock  : Mix Murabba from produced stock     -> pack_type_id + quantity (packs)
   mix_custom : Mix Murabba not in stock, made now  -> quantity (kg) + parcel_item_components */
CREATE TABLE parcel_items (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    parcel_id     INTEGER NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
    item_type     TEXT NOT NULL CHECK (item_type IN ('ingredient', 'mix_stock', 'mix_custom')),
    ingredient_id INTEGER REFERENCES ingredients(id),
    pack_type_id  INTEGER REFERENCES pack_types(id),
    quantity      REAL NOT NULL CHECK (quantity > 0),
    price         REAL NOT NULL DEFAULT 0 CHECK (price >= 0),
    CHECK (
        (item_type = 'ingredient' AND ingredient_id IS NOT NULL AND pack_type_id IS NULL) OR
        (item_type = 'mix_stock'  AND pack_type_id  IS NOT NULL AND ingredient_id IS NULL) OR
        (item_type = 'mix_custom' AND ingredient_id IS NULL     AND pack_type_id IS NULL)
    )
);

CREATE INDEX idx_parcel_items_parcel ON parcel_items(parcel_id);

CREATE TRIGGER parcel_items_no_delete BEFORE DELETE ON parcel_items
BEGIN
    SELECT RAISE(ABORT, 'Items of a saved parcel cannot be deleted');
END;

/* Ingredient breakdown of a custom mix line (only for item_type = 'mix_custom') */
CREATE TABLE parcel_item_components (
    id             INTEGER PRIMARY KEY AUTOINCREMENT,
    parcel_item_id INTEGER NOT NULL REFERENCES parcel_items(id) ON DELETE CASCADE,
    ingredient_id  INTEGER NOT NULL REFERENCES ingredients(id),
    quantity_kg    REAL NOT NULL CHECK (quantity_kg > 0)
);

/* 6. TODAY EXPENSES (tab: "Expenses") */
CREATE TABLE expenses (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    expense_date TEXT NOT NULL DEFAULT (date('now', '+5 hours')),
    description  TEXT NOT NULL,
    amount       REAL NOT NULL CHECK (amount > 0),
    created_by   INTEGER NOT NULL REFERENCES users(id),
    created_at   TEXT NOT NULL DEFAULT (datetime('now', '+5 hours'))
);

CREATE INDEX idx_expenses_date ON expenses(expense_date);

/* ---------------------------------------------------------------
   VIEWS
   --------------------------------------------------------------- */

/* Mix Murabba pack stock = made - sent (returned parcels come back to stock) */
CREATE VIEW v_pack_stock AS
SELECT
    pt.id   AS pack_type_id,
    pt.name AS pack_name,
    COALESCE((SELECT SUM(po.packs_made) FROM production_outputs po
              WHERE po.pack_type_id = pt.id), 0) AS packs_made,
    COALESCE((SELECT SUM(pi.quantity) FROM parcel_items pi
              JOIN parcels p ON p.id = pi.parcel_id
              WHERE pi.pack_type_id = pt.id AND pi.item_type = 'mix_stock'
                AND p.status <> 'returned'), 0) AS packs_sent,
    COALESCE((SELECT SUM(po.packs_made) FROM production_outputs po
              WHERE po.pack_type_id = pt.id), 0)
  - COALESCE((SELECT SUM(pi.quantity) FROM parcel_items pi
              JOIN parcels p ON p.id = pi.parcel_id
              WHERE pi.pack_type_id = pt.id AND pi.item_type = 'mix_stock'
                AND p.status <> 'returned'), 0) AS packs_in_stock
FROM pack_types pt;

/* Ingredient usage in production, per day */
CREATE VIEW v_ingredient_usage AS
SELECT pr.production_date, i.name AS ingredient, SUM(pi.quantity_kg) AS kg_used
FROM production_ingredients pi
JOIN productions pr ON pr.id = pi.production_id
JOIN ingredients i  ON i.id  = pi.ingredient_id
GROUP BY pr.production_date, i.name;

/* Money ledger: + received money, - delivery charges, - expenses */
CREATE VIEW v_ledger AS
SELECT sent_date AS entry_date, 'delivery_charge' AS entry_type, id AS ref_id,
       COALESCE(customer_name, parcel_no, 'Parcel ' || id) AS description, -delivery_charge AS amount
FROM parcels WHERE delivery_charge > 0
UNION ALL
SELECT date(status_updated_at), 'parcel_received', id,
       COALESCE(customer_name, parcel_no, 'Parcel ' || id), received_amount
FROM parcels WHERE status = 'delivered' AND received_amount > 0
UNION ALL
SELECT expense_date, 'expense', id, description, -amount
FROM expenses;

/* Total balance (ADMIN ONLY: enforced in the app, not shown to user/viewer) */
CREATE VIEW v_total_balance AS
SELECT COALESCE(SUM(amount), 0) AS balance FROM v_ledger;

/* Daily summary */
CREATE VIEW v_daily_summary AS
SELECT entry_date,
       SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END)                         AS money_in,
       SUM(CASE WHEN entry_type = 'delivery_charge' THEN -amount ELSE 0 END)    AS delivery_charges,
       SUM(CASE WHEN entry_type = 'expense' THEN -amount ELSE 0 END)            AS expenses,
       SUM(amount)                                                               AS net
FROM v_ledger
GROUP BY entry_date;

/* Admin daily report: parcels sent each day and what happened to them */
CREATE VIEW v_daily_parcel_report AS
SELECT sent_date,
       COUNT(*)                                           AS parcels_sent,
       SUM(status = 'delivered')                          AS delivered,
       SUM(status = 'returned')                           AS returned,
       SUM(status = 'in_process')                         AS pending,
       SUM(received_amount)                               AS money_in,
       SUM(COALESCE(delivery_charge, 0))                  AS delivery_charges,
       SUM(received_amount) - SUM(COALESCE(delivery_charge, 0)) AS net,
       CASE WHEN SUM(status = 'in_process') = 0 THEN 'All completed'
            ELSE SUM(status = 'in_process') || ' pending' END AS day_status
FROM parcels
GROUP BY sent_date;

/* Parcels that still have empty boxes ("Waiting for details") */
CREATE VIEW v_parcels_incomplete AS
SELECT p.*,
       (parcel_no IS NULL) + (customer_name IS NULL) + (city IS NULL)
     + (total_price IS NULL) + (delivery_charge IS NULL)
     + (NOT EXISTS (SELECT 1 FROM parcel_items i WHERE i.parcel_id = p.id)) AS empty_boxes
FROM parcels p
WHERE parcel_no IS NULL OR customer_name IS NULL OR city IS NULL
   OR total_price IS NULL OR delivery_charge IS NULL
   OR NOT EXISTS (SELECT 1 FROM parcel_items i WHERE i.parcel_id = p.id);
