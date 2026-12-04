/* Honey Mix Murabba: website logic (talks to Supabase) */
(() => {
const CFG = window.HM_CONFIG || {};
const DOMAIN = CFG.emailDomain || 'honeymix.app';
const $ = id => document.getElementById(id);
const esc = v => String(v ?? '').replace(/[&<>"']/g, c => '&#' + c.charCodeAt(0) + ';');
const num = v => (v === null || v === undefined || v === '') ? null : Number(v);
const rs = n => 'Rs ' + Math.abs(Number(n) || 0).toLocaleString('en-PK', { maximumFractionDigits: 2 });
const signed = n => (n < 0 ? '- ' : '+ ') + rs(n);
const qty = n => Number(n).toLocaleString('en-PK', { maximumFractionDigits: 2 });
const MISS = '<span class="miss">Not filled</span>';
const tx = v => (v === null || v === undefined || v === '') ? MISS : esc(v);
const stName = { in_process: 'In process', delivered: 'Delivered', returned: 'Returned' };

/* Pakistan date */
const pkNow = () => { const n = new Date(); return new Date(n.getTime() + (n.getTimezoneOffset() + 300) * 60000); };
const isoOf = d => d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0');
const todayISO = () => isoOf(pkNow());
const addDays = (iso, k) => { const [y, m, d] = iso.split('-').map(Number); const x = new Date(y, m - 1, d + k); return isoOf(x); };
const labDate = (iso, long) => { const [y, m, d] = iso.split('-').map(Number); return new Date(y, m - 1, d).toLocaleDateString('en-GB', long ? { weekday: 'long', day: 'numeric', month: 'long' } : { day: '2-digit', month: 'short' }); };

let toastT;
const toast = (msg, bad) => { const t = $('toast'); t.textContent = msg; t.className = 'toast' + (bad ? ' err' : ''); clearTimeout(toastT); toastT = setTimeout(() => t.classList.add('hide'), bad ? 6000 : 3000); };
const errMsg = e => (e && (e.message || e.error_description)) || String(e);
const showErr = (id, e) => { const b = $(id); if (!e) { b.classList.add('hide'); return; } b.textContent = errMsg(e); b.classList.remove('hide'); };
const busy = (btn, on) => { if (!btn) return; btn.disabled = on; if (on) { btn.dataset.t = btn.textContent; btn.textContent = 'Saving...'; } else if (btn.dataset.t) btn.textContent = btn.dataset.t; };

if (!CFG.url || !CFG.anonKey || CFG.url.includes('YOUR-')) {
  $('loginErr').textContent = 'Website is not connected to the database yet. Put the Supabase URL and anon key in config.js.';
  $('loginErr').classList.remove('hide');
  $('loginBtn').disabled = true;
  return;
}
const sb = window.supabase.createClient(CFG.url, CFG.anonKey);
const rpc = async (fn, args) => { const { data, error } = await sb.rpc(fn, args || {}); if (error) throw error; return data; };

let me = null;            // {username, role}
let PACKS = [];           // pack_stock rows
let ING = [];             // ingredients

/* ---------- login / logout ---------- */
$('loginForm').addEventListener('submit', async e => {
  e.preventDefault();
  showErr('loginErr', null);
  const u = $('lu').value.trim().toLowerCase();
  const email = u.includes('@') ? u : u + '@' + DOMAIN;
  busy($('loginBtn'), true);
  const { error } = await sb.auth.signInWithPassword({ email, password: $('lp').value });
  busy($('loginBtn'), false);
  if (error) { showErr('loginErr', { message: 'Wrong username or password' }); return; }
  $('lp').value = '';
  await start();
});
$('logout').addEventListener('click', async () => { await sb.auth.signOut(); me = null; location.hash = ''; showLogin(); });

const showLogin = () => {
  ['hdr', 'nav'].forEach(id => $(id).classList.add('hide'));
  document.querySelectorAll('.view').forEach(s => s.classList.toggle('on', s.id === 'v-login'));
};

async function start() {
  const { data: { session } } = await sb.auth.getSession();
  if (!session) { showLogin(); return; }
  const { data: prof } = await sb.from('profiles').select('username, role').eq('id', session.user.id).maybeSingle();
  if (!prof) {
    await sb.auth.signOut();
    showLogin();
    showErr('loginErr', { message: 'This account has no access. Ask the admin.' });
    return;
  }
  me = prof;
  $('uname').textContent = me.username;
  $('today').textContent = 'Okara, Pakistan, ' + pkNow().toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' });
  $('hdr').classList.remove('hide');
  $('nav').classList.remove('hide');
  document.querySelectorAll('[data-roles]').forEach(el => el.classList.toggle('hide', !el.dataset.roles.split(' ').includes(me.role)));
  try {
    const ir = await sb.from('ingredients').select('id, name').order('sort');
    ING = ir.data || [];
    await loadPacks();
  } catch (e) { toast(errMsg(e), true); }
  initForms();
  route();
}

/* ---------- navigation ---------- */
const allowed = v => { const a = document.querySelector(`.tabs a[data-v="${v}"]`); return a && (!a.dataset.roles || a.dataset.roles.split(' ').includes(me.role)); };
async function route() {
  if (!me) return;
  let v = (location.hash || '#home').slice(1);
  if (!allowed(v)) v = 'home';
  document.querySelectorAll('.view').forEach(s => s.classList.toggle('on', s.id === 'v-' + v));
  document.querySelectorAll('.tabs a').forEach(a => a.classList.toggle('on', a.dataset.v === v));
  loadMoney();
  try { await (LOAD[v] || (() => {}))(); } catch (e) { toast(errMsg(e), true); }
}
window.addEventListener('hashchange', route);

/* ---------- shared data ---------- */
async function loadPacks() {
  PACKS = (await rpc('pack_stock')).map(p => ({ ...p, left_qty: Number(p.left_qty), weight_kg: Number(p.weight_kg) }));
}
const stockChips = () => PACKS.map(k => `<span class="chip${k.left_qty < 6 ? ' low' : ''}">${esc(k.name)}: <b>${qty(k.left_qty)}</b> left</span>`).join('')
  + `<span class="chip">Total: <b>${qty(PACKS.reduce((s, k) => s + k.left_qty * k.weight_kg, 0))}</b> kg</span>`;

async function loadMoney() {
  if (!me || me.role !== 'admin') { $('bal').classList.add('hide'); return; }
  $('bal').classList.remove('hide');
  try {
    const m = await rpc('money_summary');
    $('balv').textContent = (m.balance < 0 ? '- ' : '') + rs(m.balance);
    $('tin').textContent = '+ ' + rs(m.today_in);
    $('tdel').textContent = '- ' + rs(m.today_delivery);
    $('texp').textContent = '- ' + rs(m.today_expenses);
  } catch (e) { toast(errMsg(e), true); }
}

const itemsText = p => (p.parcel_items || []).map(i => qty(i.quantity) + ' x ' + (i.item_type === 'mix' ? (i.pack_types?.name || 'Mix Murabba') : i.description)).join(', ');
const badge = p => `<span class="st ${esc(p.status)}">${stName[p.status] || esc(p.status)}</span>`;

/* ---------- item builder (used in Send and in Fill details) ---------- */
function makeBuilder(box, totalEl, start) {
  const IT = start || [];
  const draw = () => {
    box.innerHTML = IT.map((it, i) => {
      const typ = `<div><label>Type</label><select data-i="${i}" data-k="t"><option value="mix"${it.t === 'mix' ? ' selected' : ''}>Mix Murabba</option><option value="other"${it.t === 'other' ? ' selected' : ''}>Other product</option></select></div>`;
      const del = `<button class="x" type="button" data-rm="${i}" aria-label="Remove item">&times;</button>`;
      if (it.t === 'mix') {
        const k = PACKS.find(p => p.pack_type_id === it.pk) || PACKS[0] || { name: '', left_qty: 0, weight_kg: 0 };
        const over = it.q > k.left_qty;
        return `<div class="item mix">${typ}
          <div><label>Item</label><input readonly value="Honey Mix Murabba"></div>
          <div><label>Pack</label><select data-i="${i}" data-k="pk">${PACKS.map(x => `<option value="${x.pack_type_id}"${x.pack_type_id === it.pk ? ' selected' : ''}>${esc(x.name.replace('Dabi ', ''))} (${qty(x.left_qty)} left)</option>`).join('')}</select></div>
          <div><label>Qty (dabi)</label><input type="number" min="1" step="1" inputmode="numeric" data-i="${i}" data-k="q" value="${it.q}"></div>
          <div><label>Price (Rs)</label><input type="number" min="0" inputmode="numeric" data-i="${i}" data-k="pr" value="${it.pr ?? ''}"></div>${del}
          <p class="${over ? 'minus' : 'note'}" style="grid-column:1/-1;margin:0">${over ? `Only ${qty(k.left_qty)} in stock. Add new production first.` : `${qty(k.left_qty)} ${esc(k.name)} in stock. This line = ${qty(it.q * k.weight_kg)} kg.`}</p></div>`;
      }
      return `<div class="item oth">${typ}
        <div><label>Item detail</label><input data-i="${i}" data-k="d" placeholder="e.g. Desi ghee 1 kg" value="${esc(it.d)}"></div>
        <div><label>Qty</label><input type="number" min="1" inputmode="numeric" data-i="${i}" data-k="q" value="${it.q}"></div>
        <div><label>Price (Rs)</label><input type="number" min="0" inputmode="numeric" data-i="${i}" data-k="pr" value="${it.pr ?? ''}"></div>${del}</div>`;
    }).join('') || '<p class="note" style="margin-bottom:10px">No items yet. Press "Add more item".</p>';
    sum();
  };
  const sum = () => { if (totalEl) totalEl.textContent = rs(IT.reduce((s, it) => s + (Number(it.pr) || 0), 0)); };
  /* redraw after the current event finishes, so a box losing focus never redraws mid-redraw */
  let rt;
  const later = () => { clearTimeout(rt); rt = setTimeout(draw, 0); };
  box.addEventListener('change', e => {
    const el = e.target, i = el.dataset.i, k = el.dataset.k;
    if (i == null || k === 'd' || k === 'pr' || !IT[i]) return;
    if (k === 't') IT[i] = el.value === 'mix' ? { t: 'mix', pk: PACKS[0]?.pack_type_id, q: 1, pr: '' } : { t: 'other', d: '', q: 1, pr: '' };
    else IT[i][k] = Number(el.value);
    later();
  });
  box.addEventListener('input', e => {
    const el = e.target, i = el.dataset.i, k = el.dataset.k;
    if (i == null || !IT[i]) return;
    if (k === 'd') IT[i].d = el.value;
    if (k === 'q') IT[i].q = Number(el.value);
    if (k === 'pr') { IT[i].pr = el.value; sum(); }
  });
  box.addEventListener('click', e => { const b = e.target.closest('[data-rm]'); if (b) { IT.splice(Number(b.dataset.rm), 1); later(); } });
  draw();
  return {
    add() { IT.push({ t: 'mix', pk: PACKS[0]?.pack_type_id, q: 1, pr: '' }); later(); },
    reset() { IT.length = 0; draw(); },
    redraw: draw,
    items() {
      return IT.map(it => it.t === 'mix'
        ? { type: 'mix', pack_type_id: it.pk, quantity: it.q, price: it.pr === '' ? null : Number(it.pr) }
        : { type: 'other', description: it.d, quantity: it.q, price: it.pr === '' ? null : Number(it.pr) });
    },
    check() {
      for (const it of IT) {
        if (!(it.q > 0)) return 'Quantity must be more than 0';
        if (it.t === 'other' && !String(it.d || '').trim()) return 'Write the item detail for Other product';
      }
      const need = {};
      IT.filter(it => it.t === 'mix').forEach(it => { need[it.pk] = (need[it.pk] || 0) + it.q; });
      for (const pk in need) { const k = PACKS.find(p => String(p.pack_type_id) === pk); if (k && need[pk] > k.left_qty) return `Only ${qty(k.left_qty)} of ${k.name} in stock. Add new production first.`; }
      return null;
    }
  };
}

/* ---------- forms set up once ---------- */
let sendB, formsReady = false;
function initForms() {
  if (formsReady) return;
  formsReady = true;
  sendB = makeBuilder($('items'), $('ptot'), [{ t: 'mix', pk: PACKS[0]?.pack_type_id, q: 1, pr: '' }]);
  $('addItem').addEventListener('click', () => sendB.add());
  $('sendForm').addEventListener('submit', saveParcel);
  $('prodForm').addEventListener('submit', saveProduction);
  $('expForm').addEventListener('submit', saveExpense);
  let qt;
  $('q').addEventListener('input', () => { clearTimeout(qt); qt = setTimeout(loadParcels, 300); });
  $('qd').addEventListener('change', loadParcels);
  $('qs').addEventListener('change', loadParcels);
  $('exd').addEventListener('change', loadExpenses);
  $('rf').addEventListener('change', loadReport);
  $('rt').addEventListener('change', loadReport);
  $('rf').value = addDays(todayISO(), -6);
  $('rt').value = todayISO();
  $('exd').value = todayISO();
}

/* ---------- HOME ---------- */
async function loadHome() {
  $('hdate').textContent = labDate(todayISO(), true);
  const [c, tp] = await Promise.all([rpc('home_counts'), rpc('today_parcels'), loadPacks()]);
  $('htiles').innerHTML = [['Sent today', c.sent_today], ['In process', c.in_process], ['Waiting for details', c.incomplete], ['Returned', c.returned]]
    .map(t => `<div class="tile"><div class="num">${Number(t[1])}</div><span>${t[0]}</span></div>`).join('');
  $('hstock').innerHTML = stockChips();
  $('htoday').innerHTML = tp.length ? '<thead><tr><th>Parcel no.</th><th>Name</th><th>City</th><th>Items</th><th>Status</th></tr></thead>' +
    tp.map(p => `<tr><td data-l="Parcel no.">${tx(p.parcel_no)}</td><td data-l="Name">${tx(p.customer_name)}</td><td data-l="City">${tx(p.city)}</td><td data-l="Items">${tx(p.items)}</td><td data-l="Status">${badge(p)}</td></tr>`).join('')
    : '<tr><td class="note">No parcel sent today yet.</td></tr>';
  if (me.role === 'admin') {
    const t = todayISO();
    const L = await rpc('ledger', { p_from: t, p_to: t });
    $('ledger').innerHTML = L.length ? '<thead><tr><th>Detail</th><th>Type</th><th class="n">Amount</th></tr></thead>' +
      L.map(l => `<tr><td data-l="Detail">${esc(l.description)}</td><td data-l="Type">${esc(l.entry_type)}</td><td class="n ${l.amount > 0 ? 'plus' : 'minus'}" data-l="Amount">${signed(l.amount)}</td></tr>`).join('')
      : '<tr><td class="note">Nothing yet today.</td></tr>';
  }
}

/* ---------- SEND ---------- */
async function loadSend() {
  $('sd').value = pkNow().toLocaleDateString('en-GB');
  await loadPacks();
  $('sstock').innerHTML = stockChips();
  sendB.redraw();
  await loadIncomplete();
}

async function saveParcel(e) {
  e.preventDefault();
  showErr('sendErr', null);
  const bad = sendB.check();
  if (bad) { showErr('sendErr', { message: bad }); return; }
  const p = { parcel_no: $('spn').value, customer_name: $('sn').value, city: $('sc').value, phone: $('sp').value, delivery_charge: $('sdc').value, items: sendB.items() };
  const btn = $('saveParcel'); busy(btn, true);
  try {
    await rpc('create_parcel', { p });
    ['spn', 'sn', 'sc', 'sp', 'sdc'].forEach(id => { $(id).value = ''; });
    sendB.reset();
    toast('Parcel saved');
    await loadSend();
    loadMoney();
  } catch (er) { showErr('sendErr', er); }
  busy(btn, false);
}

const FIELDS = [['parcel_no', 'Parcel number'], ['customer_name', 'Customer name'], ['city', 'City'], ['phone', 'Phone'], ['delivery_charge', 'Delivery charge (Rs)']];
const missingOf = p => FIELDS.filter(f => f[0] !== 'phone' && (p[f[0]] === null || p[f[0]] === '')).map(f => f[1].replace(' (Rs)', ''))
  .concat(Number(p.item_count ?? (p.parcel_items || []).length) ? [] : ['Items']);

let incOpen = null, incList = [], incB = null;
async function loadIncomplete() {
  incList = await rpc('incomplete_parcels');
  drawIncomplete();
}
function detailsForm(p, adminEdit) {
  const lockAll = !adminEdit;
  const hasItems = Number(p.item_count ?? (p.parcel_items || []).length) > 0;
  return `<form class="fillForm" data-id="${p.id}"><div class="f2">${FIELDS.map(f => {
    const v = p[f[0]], filled = !(v === null || v === '');
    const isNum = f[0] === 'delivery_charge';
    if (filled && lockAll) return `<div><label>${f[1]} <span class="lock">(locked)</span></label><input readonly value="${esc(isNum ? rs(v) : v)}"></div>`;
    return `<div><label>${f[1]}</label><input name="${f[0]}" ${isNum ? 'type="number" min="0" inputmode="numeric"' : ''} placeholder="Fill now" value="${filled ? esc(v) : ''}"></div>`;
  }).join('')}</div>
  ${hasItems && !adminEdit ? '' : `<p class="note" style="margin:4px 0 8px">${hasItems ? 'Add more items (existing items stay):' : 'Items in this parcel:'}</p><div class="fillItems"></div><button class="btn ghost sm fillAdd" type="button">+ Add more item</button>`}
  <div class="row" style="margin-top:12px"><button class="btn">Save details</button><button class="btn ghost fillClose" type="button">Close</button><span class="note">${adminEdit ? 'Admin can correct any box.' : 'Filled boxes cannot be changed. Only admin can correct them.'}</span></div>
  <div class="err-box hide fillErr"></div></form>`;
}
function wireDetails(root, p, adminEdit, after) {
  const f = root.querySelector('.fillForm');
  const ib = f.querySelector('.fillItems');
  const b = ib ? makeBuilder(ib, null, []) : null;
  if (b) f.querySelector('.fillAdd').addEventListener('click', () => b.add());
  f.querySelector('.fillClose').addEventListener('click', () => after(false));
  f.addEventListener('submit', async e => {
    e.preventDefault();
    const er = f.querySelector('.fillErr'); er.classList.add('hide');
    const data = {};
    f.querySelectorAll('input[name]').forEach(i => { if (adminEdit || i.value.trim() !== '') data[i.name] = i.value; });
    if (b) { const bad = b.check(); if (bad) { er.textContent = bad; er.classList.remove('hide'); return; } const its = b.items(); if (its.length) data.items = its; }
    const btn = f.querySelector('.btn:not(.ghost)'); busy(btn, true);
    try { await rpc('fill_parcel', { p_id: p.id, p: data }); toast('Details saved'); after(true); }
    catch (x) { er.textContent = errMsg(x); er.classList.remove('hide'); }
    busy(btn, false);
  });
}
function drawIncomplete() {
  const box = $('inc');
  if (!incList.length) { box.innerHTML = '<p class="note">All parcels have full details.</p>'; return; }
  box.innerHTML = incList.map(p => {
    const m = missingOf(p);
    return `<div class="incrow" data-pid="${p.id}"><div class="row" style="justify-content:space-between"><div><b>${esc(p.customer_name || p.parcel_no || 'Parcel ' + p.id)}</b> <span class="note">${labDate(p.sent_date)}${p.city ? ', ' + esc(p.city) : ''}</span><br><span class="st inc">${m.length} empty: ${esc(m.join(', '))}</span></div>${incOpen === p.id ? '' : `<button class="btn sm ghost" type="button" data-inc="${p.id}">Fill details</button>`}</div>${incOpen === p.id ? detailsForm(p, me.role === 'admin') : ''}</div>`;
  }).join('');
  if (incOpen != null) {
    const row = box.querySelector(`[data-pid="${incOpen}"]`);
    const p = incList.find(x => x.id === incOpen);
    if (row && p) wireDetails(row, p, me.role === 'admin', async saved => { incOpen = null; if (saved) { await loadSend(); loadMoney(); } else drawIncomplete(); });
  }
}
$('inc').addEventListener('click', e => { const b = e.target.closest('[data-inc]'); if (b) { incOpen = Number(b.dataset.inc); drawIncomplete(); } });

/* ---------- RECEIVE / RETURN ---------- */
let plOpen = null, plMode = 'status', plRows = [];
async function loadParcels() {
  const t = $('q').value.trim().replace(/[,()%*\\]/g, ' ');
  let q = sb.from('parcels').select('*, parcel_items(*, pack_types(name))').order('id', { ascending: false }).limit(200);
  if (t) q = q.or(`customer_name.ilike.%${t}%,city.ilike.%${t}%,parcel_no.ilike.%${t}%`);
  if ($('qd').value) q = q.eq('sent_date', $('qd').value);
  if ($('qs').value) q = q.eq('status', $('qs').value);
  const { data, error } = await q;
  if (error) { toast(errMsg(error), true); return; }
  plRows = data;
  drawParcels();
}
function drawParcels() {
  const admin = me.role === 'admin';
  $('plist').innerHTML = '<thead><tr><th>Date</th><th>Parcel no.</th><th>Name</th><th>City</th><th>Items</th><th>Status</th><th class="n">Price</th><th class="n">Delivery</th><th class="n">Received</th><th class="n">Net</th><th></th></tr></thead>' +
    (plRows.length ? plRows.map(p => {
      const del = num(p.delivery_charge), net = Number(p.received_amount) - (del || 0);
      const canUpd = p.status === 'in_process' || admin;
      const inc = missingOf(p).length ? ' <span class="st inc">Details missing</span>' : '';
      const row = `<tr><td data-l="Date">${labDate(p.sent_date)}</td><td data-l="Parcel no.">${tx(p.parcel_no)}</td><td data-l="Name"><b>${tx(p.customer_name)}</b></td><td data-l="City">${tx(p.city)}</td><td data-l="Items">${tx(itemsText(p))}</td><td data-l="Status">${badge(p)}${inc}</td><td class="n" data-l="Price">${p.total_price == null ? MISS : rs(p.total_price)}</td><td class="n minus" data-l="Delivery">${del == null ? MISS : '- ' + rs(del)}</td><td class="n" data-l="Received">${Number(p.received_amount) ? rs(p.received_amount) : ''}</td><td class="n ${net >= 0 ? 'plus' : 'minus'}" data-l="Net">${p.status === 'in_process' ? '' : signed(net)}</td><td data-l="">${canUpd ? `<button class="btn sm ghost" type="button" data-upd="${p.id}">Update</button>` : ''}${admin ? ` <button class="btn sm link" type="button" data-edit="${p.id}">Edit</button>` : ''}</td></tr>`;
      if (plOpen !== p.id) return row;
      if (plMode === 'edit') return row + `<tr><td colspan="11" style="border:0;padding:0"><div class="upd" id="plEdit">${detailsForm(p, true)}</div></td></tr>`;
      return row + `<tr><td colspan="11" style="border:0;padding:0"><form class="upd" id="plUpd">
        <div class="f2"><div><label for="ra">Money received (Rs)</label><input id="ra" type="number" min="0" inputmode="numeric" value="${p.status === 'delivered' ? Number(p.received_amount) : (p.total_price == null ? '' : Number(p.total_price))}"></div>
        <div><label for="rn">Net after delivery</label><input id="rn" readonly></div></div>
        <div class="row"><button class="btn g" type="submit">Mark delivered</button><button class="btn r" type="button" id="markRet">Mark returned (no money)</button>${admin && p.status !== 'in_process' ? '<button class="btn ghost" type="button" id="markIn">Back to in process</button>' : ''}<button class="btn ghost" type="button" id="updClose">Close</button></div>
        <div class="err-box hide" id="updErr"></div></form></td></tr>`;
    }).join('') : '<tr><td colspan="11" class="note">No parcel found</td></tr>');
  const p = plRows.find(x => x.id === plOpen);
  if (!p) return;
  if (plMode === 'edit') { wireDetails($('plEdit'), p, true, async s => { plOpen = null; if (s) await loadParcels(); else drawParcels(); loadMoney(); }); return; }
  const del = num(p.delivery_charge) || 0;
  const upNet = () => { const v = Number($('ra').value) || 0; $('rn').value = signed(v - del); };
  $('ra').addEventListener('input', upNet); upNet();
  const set = async (status, amount, btn) => {
    showErr('updErr', null); busy(btn, true);
    try { await rpc('set_parcel_status', { p_id: p.id, p_status: status, p_amount: amount }); toast('Parcel marked ' + stName[status].toLowerCase()); plOpen = null; await loadParcels(); loadMoney(); }
    catch (er) { showErr('updErr', er); }
    busy(btn, false);
  };
  $('plUpd').addEventListener('submit', e => { e.preventDefault(); const v = $('ra').value; if (v === '' || Number(v) < 0) { showErr('updErr', { message: 'Enter the money received' }); return; } set('delivered', Number(v), e.submitter); });
  $('markRet').addEventListener('click', e => set('returned', 0, e.target));
  if ($('markIn')) $('markIn').addEventListener('click', e => set('in_process', 0, e.target));
  $('updClose').addEventListener('click', () => { plOpen = null; drawParcels(); });
}
$('plist').addEventListener('click', e => {
  const u = e.target.closest('[data-upd]'), ed = e.target.closest('[data-edit]');
  if (u) { plOpen = Number(u.dataset.upd); plMode = 'status'; drawParcels(); }
  if (ed) { plOpen = Number(ed.dataset.edit); plMode = 'edit'; drawParcels(); }
});

/* ---------- PRODUCTION ---------- */
async function loadProduction() {
  if (!$('pin').children.length) {
    $('pin').innerHTML = ING.map(i => `<div><label for="pi${i.id}">${esc(i.name)}</label><input id="pi${i.id}" data-ing="${i.id}" type="number" min="0" step="0.001" inputmode="decimal" placeholder="0"></div>`).join('');
    $('pout').innerHTML = PACKS.map(k => `<div><label for="po${k.pack_type_id}">${esc(k.name)}</label><input id="po${k.pack_type_id}" data-pack="${k.pack_type_id}" type="number" min="0" step="1" inputmode="numeric" placeholder="0"></div>`).join('');
  }
  const log = await rpc('production_log', { p_limit: 30 });
  $('plog').innerHTML = log.length ? '<thead><tr><th>Date</th><th>Ingredients used (kg)</th>' + PACKS.map(k => `<th class="n">${esc(k.name.replace('Dabi ', ''))}</th>`).join('') + '<th>Note</th></tr></thead>' +
    log.map(b => `<tr><td data-l="Date">${labDate(b.production_date)}</td><td data-l="Ingredients">${tx(b.ingredients)}</td>${PACKS.map(k => `<td class="n" data-l="${esc(k.name)}">${(b.outputs || {})[k.pack_type_id] || 0}</td>`).join('')}<td data-l="Note">${esc(b.notes || '')}</td></tr>`).join('')
    : '<tr><td class="note">No production saved yet.</td></tr>';
}
async function saveProduction(e) {
  e.preventDefault(); showErr('prodErr', null);
  const p = {
    notes: $('pdn').value,
    ingredients: [...document.querySelectorAll('[data-ing]')].filter(i => Number(i.value) > 0).map(i => ({ ingredient_id: Number(i.dataset.ing), kg: Number(i.value) })),
    outputs: [...document.querySelectorAll('[data-pack]')].filter(i => Number(i.value) > 0).map(i => ({ pack_type_id: Number(i.dataset.pack), packs: Math.round(Number(i.value)) }))
  };
  if (!p.ingredients.length && !p.outputs.length) { showErr('prodErr', { message: 'Enter ingredients used or dabis made' }); return; }
  const btn = $('saveProd'); busy(btn, true);
  try {
    await rpc('create_production', { p });
    document.querySelectorAll('#prodForm input').forEach(i => { i.value = ''; });
    toast('Production saved'); await loadPacks(); await loadProduction();
  } catch (er) { showErr('prodErr', er); }
  busy(btn, false);
}

/* ---------- STOCK ---------- */
async function loadStock() {
  await loadPacks();
  $('stbl').innerHTML = '<thead><tr><th>Pack</th><th class="n">Made</th><th class="n">Sent</th><th class="n">In stock</th><th class="n">Kg</th></tr></thead>' +
    PACKS.map(k => `<tr><td>${esc(k.name)}</td><td class="n">${qty(k.made)}</td><td class="n">${qty(k.sent)}</td><td class="n"><b class="num" style="font-size:22px">${qty(k.left_qty)}</b></td><td class="n">${qty(k.left_qty * k.weight_kg)}</td></tr>`).join('');
  const t = todayISO();
  const use = await rpc('ingredient_usage', { p_from: t.slice(0, 8) + '01', p_to: t });
  const mx = Math.max(1, ...use.map(u => Number(u.kg)));
  $('use').innerHTML = use.map(u => `<div class="b"><span>${esc(u.ingredient)}</span><div class="t"><i style="width:${Number(u.kg) / mx * 100}%"></i></div><span class="v">${qty(u.kg)} kg</span></div>`).join('');
}

/* ---------- EXPENSES ---------- */
let delArm = null;
async function loadExpenses() {
  const d = $('exd').value || todayISO();
  $('exh').textContent = d === todayISO() ? "Today's expenses" : 'Expenses of ' + labDate(d, true);
  const { data, error } = await sb.from('expenses').select('*').eq('expense_date', d).order('id', { ascending: false });
  if (error) { toast(errMsg(error), true); return; }
  const admin = me.role === 'admin';
  $('elist').innerHTML = data.length ? '<thead><tr><th>What for</th><th class="n">Amount</th>' + (admin ? '<th></th>' : '') + '</tr></thead>' +
    data.map(x => `<tr><td data-l="What for">${esc(x.description)}</td><td class="n minus" data-l="Amount">- ${rs(x.amount)}</td>${admin ? `<td data-l=""><button class="btn sm link" type="button" data-del="${x.id}">${delArm === x.id ? 'Tap again to delete' : 'Delete'}</button></td>` : ''}</tr>`).join('')
    : '<tr><td class="note">No expenses on this day.</td></tr>';
  $('etot').textContent = '- ' + rs(data.reduce((s, x) => s + Number(x.amount), 0));
}
async function saveExpense(e) {
  e.preventDefault(); showErr('expErr', null);
  const btn = $('saveExp'); busy(btn, true);
  const { data: { user } } = await sb.auth.getUser();
  const { error } = await sb.from('expenses').insert({ description: $('ed').value.trim(), amount: Number($('ea').value), created_by: user.id });
  busy(btn, false);
  if (error) { showErr('expErr', error); return; }
  $('ed').value = ''; $('ea').value = ''; $('exd').value = todayISO();
  toast('Expense added'); loadExpenses(); loadMoney();
}
$('elist').addEventListener('click', async e => {
  const b = e.target.closest('[data-del]'); if (!b) return;
  const id = Number(b.dataset.del);
  if (delArm !== id) { delArm = id; loadExpenses(); return; }
  delArm = null;
  const { error } = await sb.from('expenses').delete().eq('id', id);
  if (error) toast(errMsg(error), true); else toast('Expense deleted');
  loadExpenses(); loadMoney();
});

/* ---------- REPORT ---------- */
let selDay = null;
async function loadReport() {
  const f = $('rf').value, t = $('rt').value;
  if (!f || !t) return;
  const R = (await rpc('daily_report', { p_from: f, p_to: t })).map(r => ({ ...r, sent: +r.sent, delivered: +r.delivered, returned: +r.returned, pending: +r.pending, money_in: +r.money_in, delivery: +r.delivery, net: +r.net }));
  const s = k => R.reduce((a, r) => a + r[k], 0);
  const net = s('net');
  $('rtiles').innerHTML = [['Parcels sent', s('sent')], ['Delivered', s('delivered')], ['Returned', s('returned')], ['Still pending', s('pending')], ['Net money', (net < 0 ? '- ' : '') + rs(net)]]
    .map(x => `<div class="tile"><div class="num">${x[1]}</div><span>${x[0]}</span></div>`).join('');
  if (!R.find(r => r.sent_date === selDay)) selDay = R[0]?.sent_date || null;
  $('rtbl').innerHTML = '<thead><tr><th>Date</th><th class="n">Sent</th><th class="n">Delivered</th><th class="n">Returned</th><th class="n">Pending</th><th class="n">Money in</th><th class="n">Delivery</th><th class="n">Net</th><th>Day status</th></tr></thead>' +
    (R.length ? R.map(r => `<tr class="pick${r.sent_date === selDay ? ' sel' : ''}" data-day="${r.sent_date}"><td data-l="Date"><b>${labDate(r.sent_date)}</b></td><td class="n" data-l="Sent">${r.sent}</td><td class="n" data-l="Delivered">${r.delivered}</td><td class="n" data-l="Returned">${r.returned}</td><td class="n" data-l="Pending">${r.pending}</td><td class="n plus" data-l="Money in">${r.money_in ? '+ ' + rs(r.money_in) : ''}</td><td class="n minus" data-l="Delivery">- ${rs(r.delivery)}</td><td class="n ${r.net >= 0 ? 'plus' : 'minus'}" data-l="Net">${signed(r.net)}</td><td data-l="Day status">${r.pending ? `<span class="st in_process">${r.pending} pending</span>` : '<span class="st done">All completed</span>'}</td></tr>`).join('')
      : '<tr><td colspan="9" class="note">No parcels in these dates</td></tr>');
  await loadDay();
}
async function loadDay() {
  if (!selDay) { $('rdh').textContent = 'Parcels of the day'; $('rday').innerHTML = ''; return; }
  $('rdh').textContent = 'Parcels of ' + labDate(selDay, true);
  const { data, error } = await sb.from('parcels').select('*, parcel_items(*, pack_types(name))').eq('sent_date', selDay).order('id');
  if (error) { toast(errMsg(error), true); return; }
  $('rday').innerHTML = '<thead><tr><th>Parcel no.</th><th>Name</th><th>City</th><th>Items</th><th>Status</th><th class="n">Received</th><th class="n">Net</th></tr></thead>' +
    data.map(p => { const n = Number(p.received_amount) - (Number(p.delivery_charge) || 0); return `<tr><td data-l="Parcel no.">${tx(p.parcel_no)}</td><td data-l="Name">${tx(p.customer_name)}</td><td data-l="City">${tx(p.city)}</td><td data-l="Items">${tx(itemsText(p))}</td><td data-l="Status">${badge(p)}</td><td class="n" data-l="Received">${Number(p.received_amount) ? rs(p.received_amount) : ''}</td><td class="n ${n >= 0 ? 'plus' : 'minus'}" data-l="Net">${p.status === 'in_process' ? '' : signed(n)}</td></tr>`; }).join('');
}
$('rtbl').addEventListener('click', e => { const r = e.target.closest('[data-day]'); if (r) { selDay = r.dataset.day; document.querySelectorAll('#rtbl tr.sel').forEach(x => x.classList.remove('sel')); r.classList.add('sel'); loadDay(); } });

const LOAD = { home: loadHome, send: loadSend, parcels: loadParcels, production: loadProduction, stock: loadStock, expenses: loadExpenses, report: loadReport };

sb.auth.onAuthStateChange(ev => { if (ev === 'SIGNED_OUT') { me = null; showLogin(); } });
start();
})();
