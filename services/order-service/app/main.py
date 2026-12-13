"""Order service.

Checkout flow (saga with compensation):
  1. read the user's cart              -> cart-service
  2. price + reserve stock per line    -> product-service
  3. persist order in `orders` schema  -> PostgreSQL
  4. clear the cart                    -> cart-service (best effort)
If any step in 2-3 fails, previously reserved stock is released.
"""

import logging
import os
from contextlib import asynccontextmanager
from typing import List, Tuple

import httpx
from fastapi import FastAPI, HTTPException, Query
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool
from pydantic import BaseModel, Field

logging.basicConfig(
    level=os.getenv("LOG_LEVEL", "INFO"),
    format="%(asctime)s %(levelname)s %(name)s %(message)s",
)
log = logging.getLogger("order-service")

DATABASE_URL = os.getenv(
    "DATABASE_URL", "postgresql://postgres:postgres@localhost:5432/ecommerce"
)
PRODUCT_URL = os.getenv("PRODUCT_SERVICE_URL", "http://product-service:8080")
CART_URL = os.getenv("CART_SERVICE_URL", "http://cart-service:8080")
USER_ID_PATTERN = r"^[A-Za-z0-9_-]{1,64}$"

pool = ConnectionPool(
    DATABASE_URL,
    min_size=1,
    max_size=int(os.getenv("DB_POOL_SIZE", "10")),
    open=False,
    kwargs={"row_factory": dict_row},
)
http = httpx.Client(timeout=httpx.Timeout(5.0, connect=2.0))


def init_db() -> None:
    with pool.connection() as conn:
        conn.execute("SELECT pg_advisory_xact_lock(2001)")
        conn.execute("CREATE SCHEMA IF NOT EXISTS orders")
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS orders.orders (
                id          BIGSERIAL PRIMARY KEY,
                user_id     TEXT NOT NULL,
                status      TEXT NOT NULL DEFAULT 'CONFIRMED',
                total_cents INTEGER NOT NULL,
                created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
            )
            """
        )
        conn.execute(
            "CREATE INDEX IF NOT EXISTS orders_user_id_idx ON orders.orders (user_id)"
        )
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS orders.order_items (
                order_id         BIGINT NOT NULL REFERENCES orders.orders(id) ON DELETE CASCADE,
                product_id       INTEGER NOT NULL,
                name             TEXT NOT NULL,
                unit_price_cents INTEGER NOT NULL,
                quantity         INTEGER NOT NULL CHECK (quantity > 0),
                PRIMARY KEY (order_id, product_id)
            )
            """
        )
    log.info("database initialised")


@asynccontextmanager
async def lifespan(_app: FastAPI):
    pool.open(wait=True, timeout=30)
    init_db()
    yield
    pool.close()
    http.close()


app = FastAPI(title="order-service", version="1.0.0", lifespan=lifespan)


class CreateOrder(BaseModel):
    user_id: str = Field(pattern=USER_ID_PATTERN)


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


def _release(reserved: List[Tuple[int, int]]) -> None:
    for product_id, qty in reserved:
        try:
            http.post(
                f"{PRODUCT_URL}/api/products/{product_id}/release",
                json={"quantity": qty},
            ).raise_for_status()
        except httpx.HTTPError as exc:
            # In production this would go to a retry queue / outbox
            log.error("failed to release %s x product %s: %s", qty, product_id, exc)


def _load_order(conn, order_id: int):
    order = conn.execute(
        "SELECT id, user_id, status, total_cents, created_at FROM orders.orders WHERE id = %s",
        (order_id,),
    ).fetchone()
    if order is None:
        return None
    order["items"] = conn.execute(
        "SELECT product_id, name, unit_price_cents, quantity "
        "FROM orders.order_items WHERE order_id = %s ORDER BY product_id",
        (order_id,),
    ).fetchall()
    return order


@app.post("/api/orders", status_code=201)
def create_order(body: CreateOrder):
    user_id = body.user_id
    try:
        resp = http.get(f"{CART_URL}/api/cart/{user_id}")
        resp.raise_for_status()
    except httpx.HTTPError as exc:
        log.error("cart-service error: %s", exc)
        raise HTTPException(status_code=502, detail="cart service unavailable")

    items = resp.json().get("items", [])
    if not items:
        raise HTTPException(status_code=400, detail="cart is empty")

    reserved: List[Tuple[int, int]] = []
    try:
        lines = []
        for item in items:
            pid, qty = int(item["productId"]), int(item["quantity"])

            p = http.get(f"{PRODUCT_URL}/api/products/{pid}")
            if p.status_code == 404:
                raise HTTPException(status_code=400, detail=f"product {pid} no longer exists")
            p.raise_for_status()
            product = p.json()

            r = http.post(
                f"{PRODUCT_URL}/api/products/{pid}/reserve", json={"quantity": qty}
            )
            if r.status_code == 409:
                raise HTTPException(
                    status_code=409, detail=f"insufficient stock for {product['name']}"
                )
            r.raise_for_status()
            reserved.append((pid, qty))
            lines.append((pid, product["name"], product["price_cents"], qty))

        total = sum(price * qty for _, _, price, qty in lines)
        with pool.connection() as conn:
            order_id = conn.execute(
                "INSERT INTO orders.orders (user_id, total_cents) VALUES (%s, %s) RETURNING id",
                (user_id, total),
            ).fetchone()["id"]
            with conn.cursor() as cur:
                cur.executemany(
                    "INSERT INTO orders.order_items "
                    "(order_id, product_id, name, unit_price_cents, quantity) "
                    "VALUES (%s, %s, %s, %s, %s)",
                    [(order_id, *line) for line in lines],
                )
            order = _load_order(conn, order_id)
    except Exception as exc:
        _release(reserved)
        if isinstance(exc, httpx.HTTPError):
            log.error("upstream error during checkout: %s", exc)
            raise HTTPException(status_code=502, detail="upstream service error")
        raise

    try:
        http.delete(f"{CART_URL}/api/cart/{user_id}").raise_for_status()
    except httpx.HTTPError as exc:
        log.warning("order %s created but cart not cleared: %s", order_id, exc)

    log.info("order %s created for %s total=%s", order_id, user_id, total)
    return order


@app.get("/api/orders")
def list_orders(user_id: str = Query(pattern=USER_ID_PATTERN)):
    with pool.connection() as conn:
        ids = conn.execute(
            "SELECT id FROM orders.orders WHERE user_id = %s ORDER BY id DESC LIMIT 50",
            (user_id,),
        ).fetchall()
        return [_load_order(conn, row["id"]) for row in ids]


@app.get("/api/orders/{order_id}")
def get_order(order_id: int):
    with pool.connection() as conn:
        order = _load_order(conn, order_id)
    if order is None:
        raise HTTPException(status_code=404, detail="order not found")
    return order
