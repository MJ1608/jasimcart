"""Product catalog service.

Owns the `catalog` schema in PostgreSQL (schema-per-service on a shared RDS
instance). Exposes product reads plus atomic stock reserve/release endpoints
used by order-service.
"""

import logging
import os
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool
from pydantic import BaseModel, Field

logging.basicConfig(
    level=os.getenv("LOG_LEVEL", "INFO"),
    format="%(asctime)s %(levelname)s %(name)s %(message)s",
)
log = logging.getLogger("product-service")

DATABASE_URL = os.getenv(
    "DATABASE_URL", "postgresql://postgres:postgres@localhost:5432/ecommerce"
)

pool = ConnectionPool(
    DATABASE_URL,
    min_size=1,
    max_size=int(os.getenv("DB_POOL_SIZE", "10")),
    open=False,
    kwargs={"row_factory": dict_row},
)

# (sku, name, description, price_cents, list_price_cents, stock, category, rating, icon)
SEED_PRODUCTS = [
    ("SKU-1001", "Wireless Headphones", "Adaptive noise cancelling, 40-hour battery and plush memory-foam cushions.", 12999, 15999, 50, "Audio", 4.7, "headphones"),
    ("SKU-1002", "Mechanical Keyboard", "Hot-swappable switches, per-key RGB and an aluminium frame.", 8999, None, 75, "Peripherals", 4.8, "keyboard"),
    ("SKU-1003", "27\" 4K Monitor", "IPS panel, 99% sRGB and single-cable USB-C with 65W charging.", 32999, 37999, 20, "Displays", 4.6, "monitor"),
    ("SKU-1004", "Ergonomic Mouse", "Vertical design that reduces wrist strain, silent clicks.", 4999, None, 120, "Peripherals", 4.5, "mouse"),
    ("SKU-1005", "USB-C Dock", "11-in-1 hub: dual HDMI, Ethernet, SD and 100W passthrough.", 7999, 9999, 40, "Accessories", 4.4, "dock"),
    ("SKU-1006", "1080p Webcam", "Auto-focus, auto light correction and dual noise-reducing mics.", 5999, None, 60, "Accessories", 4.3, "webcam"),
    ("SKU-1007", "Smart Speaker", "Room-filling 360° sound with a built-in voice assistant.", 9999, None, 35, "Audio", 4.5, "speaker"),
    ("SKU-1008", "True Wireless Earbuds", "Active noise cancelling, IPX5 and wireless charging case.", 7999, 9999, 80, "Audio", 4.6, "earbuds"),
    ("SKU-1009", "Studio Microphone", "USB condenser mic with zero-latency monitoring for creators.", 11999, None, 25, "Audio", 4.7, "mic"),
    ("SKU-1010", "Portable SSD 1TB", "Up to 1,050 MB/s, drop-resistant and pocket sized.", 10999, 12999, 45, "Storage", 4.8, "ssd"),
    ("SKU-1011", "20,000mAh Power Bank", "65W USB-C PD - charges a laptop, phone and earbuds at once.", 4999, None, 90, "Accessories", 4.4, "battery"),
    ("SKU-1012", "Aluminium Laptop Stand", "Adjustable height, improves posture and keeps your laptop cool.", 3999, None, 70, "Accessories", 4.6, "laptop"),
]

PRODUCT_COLUMNS = (
    "id, sku, name, description, price_cents, list_price_cents, stock, category, rating, icon"
)


def init_db() -> None:
    """Idempotent schema creation + seed. The advisory lock serialises
    concurrent replicas starting at the same time."""
    with pool.connection() as conn:
        conn.execute("SELECT pg_advisory_xact_lock(1001)")
        conn.execute("CREATE SCHEMA IF NOT EXISTS catalog")
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS catalog.products (
                id          SERIAL PRIMARY KEY,
                sku         TEXT UNIQUE NOT NULL,
                name        TEXT NOT NULL,
                description TEXT,
                price_cents INTEGER NOT NULL CHECK (price_cents >= 0),
                stock       INTEGER NOT NULL DEFAULT 0 CHECK (stock >= 0)
            )
            """
        )
        # Additive, idempotent migrations for catalog metadata
        for ddl in (
            "ADD COLUMN IF NOT EXISTS list_price_cents INTEGER",
            "ADD COLUMN IF NOT EXISTS category TEXT NOT NULL DEFAULT 'General'",
            "ADD COLUMN IF NOT EXISTS rating REAL",
            "ADD COLUMN IF NOT EXISTS icon TEXT",
        ):
            conn.execute(f"ALTER TABLE catalog.products {ddl}")
        with conn.cursor() as cur:
            # Upsert catalog data but never overwrite live stock levels
            cur.executemany(
                "INSERT INTO catalog.products "
                "(sku, name, description, price_cents, list_price_cents, stock, category, rating, icon) "
                "VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s) "
                "ON CONFLICT (sku) DO UPDATE SET name = EXCLUDED.name, "
                "description = EXCLUDED.description, price_cents = EXCLUDED.price_cents, "
                "list_price_cents = EXCLUDED.list_price_cents, category = EXCLUDED.category, "
                "rating = EXCLUDED.rating, icon = EXCLUDED.icon",
                SEED_PRODUCTS,
            )
    log.info("database initialised")


@asynccontextmanager
async def lifespan(_app: FastAPI):
    pool.open(wait=True, timeout=30)
    init_db()
    yield
    pool.close()


app = FastAPI(title="product-service", version="1.0.0", lifespan=lifespan)


class StockChange(BaseModel):
    quantity: int = Field(gt=0, le=1000)


@app.get("/healthz")
def healthz():
    return {"status": "ok"}


@app.get("/readyz")
def readyz():
    try:
        with pool.connection(timeout=2) as conn:
            conn.execute("SELECT 1")
    except Exception as exc:  # noqa: BLE001
        log.warning("readiness check failed: %s", exc)
        raise HTTPException(status_code=503, detail="database unavailable")
    return {"status": "ready"}


@app.get("/api/products")
def list_products():
    with pool.connection() as conn:
        return conn.execute(
            f"SELECT {PRODUCT_COLUMNS} FROM catalog.products ORDER BY id"
        ).fetchall()


@app.get("/api/products/{product_id}")
def get_product(product_id: int):
    with pool.connection() as conn:
        row = conn.execute(
            f"SELECT {PRODUCT_COLUMNS} FROM catalog.products WHERE id = %s",
            (product_id,),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="product not found")
    return row


@app.post("/api/products/{product_id}/reserve")
def reserve_stock(product_id: int, body: StockChange):
    """Atomically decrement stock; fails with 409 rather than overselling."""
    with pool.connection() as conn:
        row = conn.execute(
            "UPDATE catalog.products SET stock = stock - %s "
            "WHERE id = %s AND stock >= %s RETURNING id, stock",
            (body.quantity, product_id, body.quantity),
        ).fetchone()
        if row is None:
            exists = conn.execute(
                "SELECT 1 FROM catalog.products WHERE id = %s", (product_id,)
            ).fetchone()
            if exists is None:
                raise HTTPException(status_code=404, detail="product not found")
            raise HTTPException(status_code=409, detail="insufficient stock")
    return row


@app.post("/api/products/{product_id}/release")
def release_stock(product_id: int, body: StockChange):
    """Compensating action for a failed order (returns reserved stock)."""
    with pool.connection() as conn:
        row = conn.execute(
            "UPDATE catalog.products SET stock = stock + %s WHERE id = %s RETURNING id, stock",
            (body.quantity, product_id),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="product not found")
    return row
