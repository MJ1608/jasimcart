'use strict';

/**
 * Cart service - stateless Node.js API backed by Redis (ElastiCache).
 * A cart is a Redis hash  cart:<userId>  { <productId>: <quantity> }  with a TTL.
 */

const express = require('express');
const { createClient } = require('redis');

const PORT = parseInt(process.env.PORT || '8080', 10);
const REDIS_URL = process.env.REDIS_URL || 'redis://localhost:6379';
const CART_TTL_SECONDS = parseInt(process.env.CART_TTL_SECONDS || '604800', 10); // 7 days
const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;

const log = (level, msg, extra = {}) =>
  console.log(JSON.stringify({ ts: new Date().toISOString(), level, service: 'cart-service', msg, ...extra }));

const redis = createClient({
  url: REDIS_URL,
  socket: { reconnectStrategy: (retries) => Math.min(retries * 200, 3000) },
});
redis.on('error', (err) => log('error', 'redis error', { error: err.message }));
redis.on('ready', () => log('info', 'redis connected'));

const cartKey = (userId) => `cart:${userId}`;
const wrap = (fn) => (req, res, next) => fn(req, res, next).catch(next);

async function readCart(userId) {
  const hash = await redis.hGetAll(cartKey(userId));
  return {
    userId,
    items: Object.entries(hash).map(([productId, qty]) => ({
      productId: Number(productId),
      quantity: Number(qty),
    })),
  };
}

const app = express();
app.disable('x-powered-by');
app.use(express.json({ limit: '10kb' }));

app.param('userId', (req, res, next, id) => {
  if (!ID_RE.test(id)) return res.status(400).json({ detail: 'invalid userId' });
  return next();
});

app.get('/healthz', (_req, res) => res.json({ status: 'ok' }));

app.get('/readyz', wrap(async (_req, res) => {
  if (!redis.isReady) return res.status(503).json({ detail: 'redis unavailable' });
  await redis.ping();
  return res.json({ status: 'ready' });
}));

app.get('/api/cart/:userId', wrap(async (req, res) => {
  res.json(await readCart(req.params.userId));
}));

app.post('/api/cart/:userId/items', wrap(async (req, res) => {
  const { productId, quantity = 1 } = req.body || {};
  if (!Number.isInteger(productId) || productId <= 0 ||
      !Number.isInteger(quantity) || quantity <= 0 || quantity > 100) {
    return res.status(400).json({ detail: 'productId and quantity (1-100) must be positive integers' });
  }
  const key = cartKey(req.params.userId);
  await redis.multi()
    .hIncrBy(key, String(productId), quantity)
    .expire(key, CART_TTL_SECONDS)
    .exec();
  return res.status(201).json(await readCart(req.params.userId));
}));

app.put('/api/cart/:userId/items/:productId', wrap(async (req, res) => {
  const productId = parseInt(req.params.productId, 10);
  const { quantity } = req.body || {};
  if (!Number.isInteger(productId) || productId <= 0 ||
      !Number.isInteger(quantity) || quantity < 0 || quantity > 100) {
    return res.status(400).json({ detail: 'quantity must be an integer 0-100 (0 removes the item)' });
  }
  const key = cartKey(req.params.userId);
  if (quantity === 0) {
    await redis.hDel(key, String(productId));
  } else {
    await redis.multi().hSet(key, String(productId), quantity).expire(key, CART_TTL_SECONDS).exec();
  }
  return res.json(await readCart(req.params.userId));
}));

app.delete('/api/cart/:userId/items/:productId', wrap(async (req, res) => {
  await redis.hDel(cartKey(req.params.userId), String(parseInt(req.params.productId, 10)));
  res.json(await readCart(req.params.userId));
}));

app.delete('/api/cart/:userId', wrap(async (req, res) => {
  await redis.del(cartKey(req.params.userId));
  res.status(204).end();
}));

// eslint-disable-next-line no-unused-vars
app.use((err, _req, res, _next) => {
  log('error', 'request failed', { error: err.message });
  res.status(500).json({ detail: 'internal error' });
});

// Start HTTP immediately so liveness passes; readiness gates traffic until Redis is up.
redis.connect().catch((err) => log('error', 'initial redis connect failed', { error: err.message }));
const server = app.listen(PORT, () => log('info', `listening on ${PORT}`));
// Keep idle connections open longer than the ALB idle timeout (60s); otherwise the
// ALB can reuse a socket the app just closed and return a 502.
server.keepAliveTimeout = 75000;
server.headersTimeout = 76000;

const shutdown = (signal) => {
  log('info', `received ${signal}, shutting down`);
  server.close(async () => {
    try { await redis.quit(); } catch (_) { /* ignore */ }
    process.exit(0);
  });
  setTimeout(() => process.exit(1), 10000).unref();
};
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
