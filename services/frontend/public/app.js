'use strict';

/* ------------------------------------------------------------------ setup */
const userId = (() => {
  let id = null;
  try { id = localStorage.getItem('userId'); } catch (_) { /* storage blocked */ }
  if (!id) {
    id = 'guest-' + Math.random().toString(36).slice(2, 10);
    try { localStorage.setItem('userId', id); } catch (_) { /* ignore */ }
  }
  return id;
})();

const ICONS = {
  headphones: '<path d="M3 15v-3a9 9 0 0 1 18 0v3"/><rect x="2" y="14" width="5" height="7" rx="2"/><rect x="17" y="14" width="5" height="7" rx="2"/>',
  keyboard: '<rect x="2" y="6" width="20" height="12" rx="2"/><path d="M6 10h.01M10 10h.01M14 10h.01M18 10h.01M6 14h.01M18 14h.01M9 14h6"/>',
  monitor: '<rect x="2" y="3" width="20" height="14" rx="2"/><path d="M8 21h8M12 17v4"/>',
  mouse: '<rect x="6" y="3" width="12" height="18" rx="6"/><path d="M12 7v4"/>',
  dock: '<rect x="3" y="8" width="18" height="8" rx="2"/><path d="M7 12h.01M10 12h4M17 12h.01M12 16v3M9 19h6"/>',
  webcam: '<circle cx="12" cy="10" r="7"/><circle cx="12" cy="10" r="3"/><path d="M8 21h8M12 17v4"/>',
  speaker: '<rect x="5" y="2" width="14" height="20" rx="3"/><circle cx="12" cy="14" r="4"/><path d="M12 6h.01"/>',
  earbuds: '<path d="M7 4a3 3 0 0 1 3 3v2a3 3 0 0 1-3 3H6v8M17 4a3 3 0 0 0-3 3v2a3 3 0 0 0 3 3h1v8"/>',
  mic: '<rect x="9" y="2" width="6" height="12" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v4M8 22h8"/>',
  ssd: '<rect x="4" y="3" width="16" height="18" rx="2"/><path d="M8 7h8M8 11h5M15 17h.01"/>',
  battery: '<rect x="2" y="7" width="17" height="10" rx="2"/><path d="M22 11v2M11 9l-2 3h4l-2 3"/>',
  laptop: '<path d="M5 5h14a1 1 0 0 1 1 1v9H4V6a1 1 0 0 1 1-1z"/><path d="M2 19h20l-2-4H4z"/>',
  grid: '<rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><rect x="14" y="14" width="7" height="7" rx="1.5"/>',
};

const CATEGORY_STYLE = {
  Audio: { bg: 'linear-gradient(135deg,#eef2ff,#e0e7ff)', fg: '#4338ca', icon: 'headphones' },
  Peripherals: { bg: 'linear-gradient(135deg,#fdf2f8,#fce7f3)', fg: '#be185d', icon: 'keyboard' },
  Displays: { bg: 'linear-gradient(135deg,#ecfeff,#cffafe)', fg: '#0e7490', icon: 'monitor' },
  Accessories: { bg: 'linear-gradient(135deg,#fff7ed,#ffedd5)', fg: '#c2410c', icon: 'dock' },
  Storage: { bg: 'linear-gradient(135deg,#f0fdf4,#dcfce7)', fg: '#15803d', icon: 'ssd' },
  General: { bg: 'linear-gradient(135deg,#f4f4f5,#e4e4e7)', fg: '#3f3f46', icon: 'grid' },
};

const state = { products: [], cart: [], category: 'All', query: '', sort: 'featured' };

/* ------------------------------------------------------------------ helpers */
const $ = (sel) => document.querySelector(sel);
const money = (c) => '$' + (c / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const svg = (name) => `<svg viewBox="0 0 24 24" aria-hidden="true">${ICONS[name] || ICONS.grid}</svg>`;
const styleFor = (cat) => CATEGORY_STYLE[cat] || CATEGORY_STYLE.General;
const stars = (r) => { const n = Math.round(r || 0); return '★'.repeat(n) + '☆'.repeat(5 - n); };
const reviewsFor = (p) => 40 + ((p.id * 137) % 460); // deterministic demo review count
const productById = (id) => state.products.find((p) => p.id === id);

function art(p, extraClass = '') {
  const st = styleFor(p.category);
  return `<div class="card-art ${extraClass}" style="background:${st.bg};color:${st.fg}" data-quick="${p.id}">${svg(p.icon || st.icon)}</div>`;
}

let toastTimer;
function toast(msg, isError = false) {
  const t = $('#toast');
  t.textContent = msg;
  t.classList.toggle('error', isError);
  t.classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.remove('show'), 2800);
}

async function api(path, opts = {}) {
  const res = await fetch(path, { headers: { 'Content-Type': 'application/json' }, ...opts });
  if (res.status === 204) return null;
  const body = await res.json().catch(() => ({}));
  if (!res.ok) {
    const detail = Array.isArray(body.detail) ? body.detail.map((d) => d.msg).join(', ') : body.detail;
    throw new Error(detail || `Request failed (${res.status})`);
  }
  return body;
}

/* ------------------------------------------------------------------ catalog */
function categories() {
  const counts = {};
  state.products.forEach((p) => { counts[p.category] = (counts[p.category] || 0) + 1; });
  return Object.entries(counts).sort((a, b) => b[1] - a[1]);
}

function renderCategoryNav() {
  const cats = [['All', state.products.length], ...categories()];
  $('#cat-nav').innerHTML = cats.map(([c]) =>
    `<button class="chip ${state.category === c ? 'active' : ''}" data-filter="${esc(c)}">${esc(c === 'All' ? 'All products' : c)}</button>`).join('');
  $('#cat-tiles').innerHTML = categories().map(([c, n]) => {
    const st = styleFor(c);
    return `<button class="cat-tile" data-filter="${esc(c)}" style="background:${st.bg};color:${st.fg}">
      ${svg(st.icon)}<div><b style="color:var(--text)">${esc(c)}</b><span>${n} product${n > 1 ? 's' : ''}</span></div></button>`;
  }).join('');
  $('#footer-cats').innerHTML = categories().map(([c]) => `<li><a href="#shop" data-filter="${esc(c)}">${esc(c)}</a></li>`).join('');
}

function visibleProducts() {
  const q = state.query.trim().toLowerCase();
  let list = state.products.filter((p) =>
    (state.category === 'All' || p.category === state.category) &&
    (!q || `${p.name} ${p.description} ${p.category}`.toLowerCase().includes(q)));
  const sorters = {
    'price-asc': (a, b) => a.price_cents - b.price_cents,
    'price-desc': (a, b) => b.price_cents - a.price_cents,
    rating: (a, b) => (b.rating || 0) - (a.rating || 0),
    featured: (a, b) => a.id - b.id,
  };
  return list.sort(sorters[state.sort]);
}

function tagFor(p) {
  if (p.stock === 0) return '<span class="tag out">Sold out</span>';
  if (p.list_price_cents && p.list_price_cents > p.price_cents) {
    return `<span class="tag">-${Math.round(100 - (p.price_cents / p.list_price_cents) * 100)}%</span>`;
  }
  if (p.stock <= 10) return '<span class="tag low">Almost gone</span>';
  return '';
}

function priceRow(p) {
  const onSale = p.list_price_cents && p.list_price_cents > p.price_cents;
  return `<div class="price-row"><span class="price">${money(p.price_cents)}</span>
    ${onSale ? `<span class="was">${money(p.list_price_cents)}</span><span class="save">Save ${money(p.list_price_cents - p.price_cents)}</span>` : ''}</div>`;
}

function stockNote(p) {
  if (p.stock === 0) return '<span class="stock-note">Out of stock</span>';
  if (p.stock <= 10) return `<span class="stock-note low">Only ${p.stock} left in stock</span>`;
  return '<span class="stock-note">In stock · ships in 24h</span>';
}

function renderProducts() {
  const list = visibleProducts();
  $('#shop-title').textContent = state.category === 'All' ? (state.query ? 'Search results' : 'All products') : state.category;
  $('#result-count').textContent = `${list.length} product${list.length === 1 ? '' : 's'}${state.query ? ` matching "${state.query}"` : ''}`;
  if (!list.length) {
    $('#products').innerHTML = '<div class="empty"><h3>No products found</h3><p>Try a different search or category.</p></div>';
    return;
  }
  $('#products').innerHTML = list.map((p) => `
    <article class="card">
      ${art(p)}${tagFor(p)}
      <div class="card-body">
        <span class="card-cat">${esc(p.category)}</span>
        <h3 data-quick="${p.id}">${esc(p.name)}</h3>
        <div class="rating"><span class="stars">${stars(p.rating)}</span>${(p.rating || 0).toFixed(1)} (${reviewsFor(p)})</div>
        ${priceRow(p)}
        ${stockNote(p)}
        <button class="btn btn-primary" data-add="${p.id}" ${p.stock === 0 ? 'disabled' : ''}>${p.stock === 0 ? 'Sold out' : 'Add to cart'}</button>
      </div>
    </article>`).join('');
}

function setFilter(cat) {
  state.category = cat;
  renderCategoryNav();
  renderProducts();
  document.getElementById('shop').scrollIntoView({ behavior: 'smooth' });
}

async function loadProducts() {
  state.products = await api('/api/products');
  renderCategoryNav();
  renderProducts();
}

/* ------------------------------------------------------------------ cart */
function cartCount() { return state.cart.reduce((n, i) => n + i.quantity, 0); }
function cartSubtotal() {
  return state.cart.reduce((sum, i) => sum + (productById(i.productId)?.price_cents || 0) * i.quantity, 0);
}

function renderCart() {
  const count = cartCount();
  const badge = $('#cart-count');
  badge.hidden = count === 0;
  if (badge.textContent !== String(count)) {
    badge.textContent = count;
    badge.classList.remove('bump'); void badge.offsetWidth; badge.classList.add('bump');
  }

  if (!state.cart.length) {
    $('#cart-items').innerHTML = `<div class="cart-empty"><div>🛒</div><h4>Your cart is empty</h4>
      <p>Looks like you haven't added anything yet.</p><button class="btn btn-ghost" data-close data-goto-shop>Start shopping</button></div>`;
  } else {
    $('#cart-items').innerHTML = state.cart.map((i) => {
      const p = productById(i.productId) || { id: i.productId, name: `Product #${i.productId}`, price_cents: 0, category: 'General' };
      const st = styleFor(p.category);
      return `<div class="cart-line">
        <div class="thumb" style="background:${st.bg};color:${st.fg}">${svg(p.icon || st.icon)}</div>
        <div><h4>${esc(p.name)}</h4><div class="unit">${money(p.price_cents)} each</div>
          <div class="qty"><button data-qty="${p.id}" data-delta="-1" aria-label="Decrease">−</button><span>${i.quantity}</span><button data-qty="${p.id}" data-delta="1" aria-label="Increase">+</button></div></div>
        <div class="line-right"><b>${money(p.price_cents * i.quantity)}</b><button class="remove" data-remove="${p.id}">Remove</button></div>
      </div>`;
    }).join('');
  }
  const sub = cartSubtotal();
  $('#cart-subtotal').textContent = money(sub);
  $('#cart-total').textContent = money(sub);
  $('#checkout').disabled = !state.cart.length;
}

async function loadCart() {
  const cart = await api(`/api/cart/${userId}`);
  state.cart = cart.items.sort((a, b) => a.productId - b.productId);
  renderCart();
}

async function addToCart(id, btn) {
  const p = productById(id);
  if (btn) { btn.disabled = true; btn.textContent = 'Adding…'; }
  try {
    const cart = await api(`/api/cart/${userId}/items`, { method: 'POST', body: JSON.stringify({ productId: id, quantity: 1 }) });
    state.cart = cart.items.sort((a, b) => a.productId - b.productId);
    renderCart();
    toast(`✓ ${p ? p.name : 'Item'} added to cart`);
    if (btn) { btn.textContent = 'Added ✓'; setTimeout(() => { btn.textContent = 'Add to cart'; btn.disabled = false; }, 900); }
  } catch (e) {
    toast(e.message, true);
    if (btn) { btn.textContent = 'Add to cart'; btn.disabled = false; }
  }
}

async function setQuantity(id, quantity) {
  try {
    const cart = await api(`/api/cart/${userId}/items/${id}`, { method: 'PUT', body: JSON.stringify({ quantity: Math.max(0, Math.min(100, quantity)) }) });
    state.cart = cart.items.sort((a, b) => a.productId - b.productId);
    renderCart();
  } catch (e) { toast(e.message, true); }
}

function openDrawer() { $('#drawer').classList.add('open'); $('#drawer').setAttribute('aria-hidden', 'false'); document.body.classList.add('no-scroll'); }
function closeDrawer() { $('#drawer').classList.remove('open'); $('#drawer').setAttribute('aria-hidden', 'true'); document.body.classList.remove('no-scroll'); }

/* ------------------------------------------------------------------ modal */
function openModal(html) {
  $('#modal-body').innerHTML = html;
  $('#modal').classList.add('open');
  $('#modal').setAttribute('aria-hidden', 'false');
  document.body.classList.add('no-scroll');
}
function closeModal() {
  $('#modal').classList.remove('open');
  $('#modal').setAttribute('aria-hidden', 'true');
  if (!$('#drawer').classList.contains('open')) document.body.classList.remove('no-scroll');
}

function quickView(id) {
  const p = productById(id);
  if (!p) return;
  openModal(`<div class="quick">${art(p)}
    <div class="quick-body">
      <span class="card-cat">${esc(p.category)}</span>
      <h2>${esc(p.name)}</h2>
      <div class="rating"><span class="stars">${stars(p.rating)}</span>${(p.rating || 0).toFixed(1)} · ${reviewsFor(p)} reviews</div>
      ${priceRow(p)}
      <p>${esc(p.description)}</p>
      <ul><li>Free shipping &amp; 30-day returns</li><li>2-year manufacturer warranty</li><li>SKU: ${esc(p.sku)}</li></ul>
      ${stockNote(p)}
      <button class="btn btn-primary btn-lg" data-add="${p.id}" ${p.stock === 0 ? 'disabled' : ''}>${p.stock === 0 ? 'Sold out' : 'Add to cart'}</button>
    </div></div>`);
}

/* ------------------------------------------------------------------ orders */
async function checkout() {
  const btn = $('#checkout');
  btn.disabled = true; btn.textContent = 'Placing order…';
  try {
    const order = await api('/api/orders', { method: 'POST', body: JSON.stringify({ user_id: userId }) });
    closeDrawer();
    openModal(`<div class="success"><div class="check">✓</div><h2>Thank you for your order!</h2>
      <p class="muted">Order <b>#${order.id}</b> is confirmed and will ship within 24 hours.</p>
      <div class="order-box">${order.items.map((i) => `<div class="row"><span>${esc(i.name)} × ${i.quantity}</span><span>${money(i.unit_price_cents * i.quantity)}</span></div>`).join('')}
        <div class="row total"><span>Total paid</span><span>${money(order.total_cents)}</span></div></div>
      <button class="btn btn-primary" data-close>Continue shopping</button></div>`);
    await Promise.all([loadProducts(), loadCart()]);
  } catch (e) {
    toast(e.message, true);
    await Promise.all([loadProducts(), loadCart()]).catch(() => {});
  } finally {
    btn.textContent = 'Checkout securely';
    btn.disabled = !state.cart.length;
  }
}

async function showOrders() {
  openModal('<div class="orders-list"><h2>My orders</h2><p class="muted">Loading…</p></div>');
  try {
    const orders = await api(`/api/orders?user_id=${encodeURIComponent(userId)}`);
    const body = orders.length ? orders.map((o) => `
      <div class="order-card">
        <header><b>Order #${o.id}</b><span class="status">${esc(o.status)}</span>
          <span class="muted">${new Date(o.created_at).toLocaleString()}</span><b>${money(o.total_cents)}</b></header>
        ${o.items.map((i) => `<div class="row"><span>${esc(i.name)} × ${i.quantity}</span><span>${money(i.unit_price_cents * i.quantity)}</span></div>`).join('')}
      </div>`).join('')
      : '<div class="cart-empty"><div>📦</div><h4>No orders yet</h4><p>When you place an order it will show up here.</p></div>';
    $('#modal-body').innerHTML = `<div class="orders-list"><h2>My orders</h2>${body}</div>`;
  } catch (e) {
    $('#modal-body').innerHTML = `<div class="orders-list"><h2>My orders</h2><p class="muted">${esc(e.message)}</p></div>`;
  }
}

/* ------------------------------------------------------------------ events */
document.addEventListener('click', (e) => {
  const t = e.target.closest('[data-add],[data-quick],[data-filter],[data-qty],[data-remove],[data-close]');
  if (!t) return;
  if (t.dataset.add) { e.preventDefault(); addToCart(Number(t.dataset.add), t); return; }
  if (t.dataset.quick) { quickView(Number(t.dataset.quick)); return; }
  if (t.dataset.filter) { e.preventDefault(); closeModal(); setFilter(t.dataset.filter); return; }
  if (t.dataset.qty) {
    const id = Number(t.dataset.qty);
    const line = state.cart.find((i) => i.productId === id);
    setQuantity(id, (line ? line.quantity : 0) + Number(t.dataset.delta));
    return;
  }
  if (t.dataset.remove) { setQuantity(Number(t.dataset.remove), 0); return; }
  if (t.hasAttribute('data-close')) {
    if (t.closest('#drawer')) closeDrawer(); else closeModal();
    if (t.hasAttribute('data-goto-shop')) document.getElementById('shop').scrollIntoView({ behavior: 'smooth' });
  }
});

document.addEventListener('keydown', (e) => { if (e.key === 'Escape') { closeModal(); closeDrawer(); } });
$('#cart-btn').addEventListener('click', openDrawer);
$('#orders-btn').addEventListener('click', showOrders);
$('#checkout').addEventListener('click', checkout);
$('#sort').addEventListener('change', (e) => { state.sort = e.target.value; renderProducts(); });

let searchTimer;
$('#search').addEventListener('input', (e) => {
  clearTimeout(searchTimer);
  searchTimer = setTimeout(() => {
    state.query = e.target.value;
    if (state.query) state.category = 'All';
    renderCategoryNav();
    renderProducts();
  }, 150);
});
$('#search').addEventListener('keydown', (e) => { if (e.key === 'Enter') document.getElementById('shop').scrollIntoView({ behavior: 'smooth' }); });

$('#newsletter').addEventListener('submit', (e) => {
  e.preventDefault();
  e.target.reset();
  toast('🎉 Thanks for subscribing! Check your inbox for 10% off.');
});

/* ------------------------------------------------------------------ init */
document.querySelectorAll('[data-icon]').forEach((el) => {
  const name = el.dataset.icon;
  if (el.classList.contains('float-card')) {
    const st = styleFor({ headphones: 'Audio', monitor: 'Displays', keyboard: 'Peripherals' }[name]);
    el.insertAdjacentHTML('afterbegin', `<div class="art" style="background:${st.bg};color:${st.fg}">${svg(name)}</div>`);
  } else {
    el.innerHTML = svg(name);
  }
});
$('#year').textContent = new Date().getFullYear();

(async () => {
  try {
    await loadProducts();
    await loadCart();
  } catch (e) {
    $('#products').innerHTML = `<div class="empty"><h3>We couldn't load the store</h3><p>${esc(e.message)}</p></div>`;
  }
})();
