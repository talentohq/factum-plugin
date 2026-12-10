// The plugin's logic, with no Qt in it: it turns what `factum --json` printed into the summary
// the bar and the card show. The tests load this file under node (tests/model.test.mjs).
//
// Everything factum prints is treated as untrusted text: parsed defensively, with sizes,
// lengths and counts capped, and never handed to a shell.

var MAX_OUTPUT = 4 * 1024 * 1024 // bytes of JSON read from one command
var MAX_NAME = 60 // characters of a client name shown
var MAX_ROWS = 200 // clients or invoices kept from one answer

// "1234.56" → 123456 (whole cents, as factum stores money). Anything else → 0.
function cents(value) {
  var s = String(value === undefined || value === null ? "" : value).trim()
  var m = /^(-?)(\d{1,15})(?:\.(\d{1,2}))?$/.exec(s)
  if (!m) return 0
  var frac = (m[3] || "") + "00"
  var n = parseInt(m[2], 10) * 100 + parseInt(frac.slice(0, 2), 10)
  return m[1] === "-" ? -n : n
}

// "2.5" → 2500, "1.125" → 1125 (thousandths of an hour, as factum keeps them), so sums stay
// exact. Anything else → 0.
function milliHours(value) {
  var s = String(value === undefined || value === null ? "" : value).trim()
  var m = /^(\d{1,9})(?:\.(\d{1,3}))?$/.exec(s)
  if (!m) return 0
  return parseInt(m[1], 10) * 1000 + parseInt(((m[2] || "") + "000").slice(0, 3), 10)
}

// Control characters and line separators. Built from a string: QML's parser rejects U+2028 in a
// regular expression literal.
var CONTROL = new RegExp("[\\u0000-\\u001f\\u007f-\\u009f\\u2028\\u2029]+", "g")

// Plain, short, single-line text: no control characters, capped length.
function clean(value, max) {
  var s = String(value === undefined || value === null ? "" : value)
  s = s.replace(CONTROL, " ").replace(/\s+/g, " ").trim()
  var limit = max || MAX_NAME
  if (s.length > limit) s = s.slice(0, limit - 1).trim() + "…"
  return s
}

// A three-letter currency code, or "" if it is not one.
function currencyCode(value) {
  var s = String(value || "").toUpperCase()
  return /^[A-Z]{3}$/.test(s) ? s : ""
}

function int(value, fallback) {
  var n = Number(value)
  return isFinite(n) ? Math.round(n) : (fallback === undefined ? 0 : fallback)
}

// An invoice number safe to pass to `factum open` as one argument ("2026-045", "F/2026/7"), or
// "" if it does not look like one (it could otherwise pass for an option).
function invoiceId(value) {
  var s = String(value || "")
  return /^[A-Za-z0-9][A-Za-z0-9._\/-]{0,39}$/.test(s) ? s : ""
}

// Is this text more than MAX_OUTPUT bytes once encoded as UTF-8? The bar reads factum through
// `head -c MAX_OUTPUT+1`, so a longer answer arrives cut and must be an error, not bad JSON.
function overCap(text) {
  if (text.length > MAX_OUTPUT) return true
  if (text.length * 3 <= MAX_OUTPUT) return false
  var bytes = 0
  for (var i = 0; i < text.length; i++) {
    var c = text.charCodeAt(i)
    bytes += c < 0x80 ? 1 : c < 0x800 ? 2 : (c >= 0xd800 && c < 0xdc00) ? 4 : (c >= 0xdc00 && c < 0xe000) ? 0 : 3
    if (bytes > MAX_OUTPUT) return true
  }
  return false
}

// One `factum --json` answer: {ok, data, code, message}. Never throws.
function envelope(raw) {
  var text = String(raw || "")
  if (text.length === 0) return { ok: false, data: null, code: "no_output", message: "" }
  if (overCap(text)) return { ok: false, data: null, code: "too_large", message: "" }
  var parsed
  try {
    parsed = JSON.parse(text)
  } catch (e) {
    return { ok: false, data: null, code: "bad_json", message: "" }
  }
  if (!parsed || typeof parsed !== "object") return { ok: false, data: null, code: "bad_json", message: "" }
  if (parsed.ok === true) return { ok: true, data: parsed.data || {}, code: "", message: "" }
  var err = parsed.error || {}
  return { ok: false, data: null, code: clean(err.code, 40) || "error", message: clean(err.message, 160) }
}

// One command's answer, as kept by the bar ({code, stdout, tooLarge}): an answer cut off for
// being larger than MAX_OUTPUT is an error, not an empty answer.
function answer(run) {
  var r = run || {}
  if (r.tooLarge) return { ok: false, data: null, code: "too_large", message: "" }
  return envelope(r.stdout)
}

// The calendar quarter of a date: {year, quarter, period: "2026-Q4"}.
function quarterOf(date) {
  var d = date || new Date()
  var q = Math.floor(d.getMonth() / 3) + 1
  return { year: d.getFullYear(), quarter: q, period: d.getFullYear() + "-Q" + q }
}

// The commands the plugin runs, in order. `aging` is the one that matters; the rest only add
// blocks to the card, and a failure in one of them just leaves its block out.
function jobs(date) {
  return [
    { key: "aging", args: ["report", "aging"] },
    { key: "drafts", args: ["invoice", "list", "--status", "draft", "--limit", "100"] },
    { key: "recurring", args: ["recurring", "due"] },
    { key: "time", args: ["time", "list", "--unbilled"] },
    { key: "period", args: ["report", "period", quarterOf(date).period] }
  ]
}

// Who owes you, per currency and per client, from `factum report aging`.
function owed(data) {
  var totals = []
  var list = Array.isArray(data.totals) ? data.totals.slice(0, MAX_ROWS) : []
  for (var i = 0; i < list.length; i++) {
    var t = list[i] || {}
    var currency = currencyCode(t.currency)
    var outstanding = cents(t.outstanding)
    if (!currency || outstanding <= 0) continue
    totals.push({ currency: currency, outstanding: outstanding, overdue: Math.max(0, cents(t.overdue)), invoices: Math.max(0, int(t.invoices)) })
  }
  // The main currency is the one with the most invoices owed (then the largest sum): the bar
  // shows it, and the others are counted as "+1".
  totals.sort(function(a, b) { return b.invoices - a.invoices || b.outstanding - a.outstanding || (a.currency < b.currency ? -1 : 1) })

  // One row per client and currency. Days come from the invoices: the most overdue one, or,
  // when none is overdue yet, the one due soonest (negative days).
  var byKey = {}
  var rows = []
  var invoices = Array.isArray(data.invoices) ? data.invoices.slice(0, 5000) : []
  for (var j = 0; j < invoices.length; j++) {
    var inv = invoices[j] || {}
    var cur = currencyCode(inv.currency)
    var amount = cents(inv.outstanding)
    if (!cur || amount <= 0) continue
    var key = String(inv.client || inv.client_name || "") + "\u0000" + cur
    var days = int(inv.days_overdue)
    var row = byKey[key]
    if (!row) {
      row = { name: clean(inv.client_name || inv.client) || "?", currency: cur, outstanding: 0, overdue: 0, invoices: 0, days: days, invoice: invoiceId(inv.id) }
      byKey[key] = row
      rows.push(row)
    }
    row.outstanding += amount
    if (days > 0) row.overdue += amount
    row.invoices += 1
    if (days > row.days) { row.days = days; row.invoice = invoiceId(inv.id) }
  }
  // Most overdue first; among those not yet due, the soonest due first.
  rows.sort(function(a, b) { return b.days - a.days || b.outstanding - a.outstanding || (a.name < b.name ? -1 : 1) })
  if (rows.length > MAX_ROWS) rows = rows.slice(0, MAX_ROWS)

  var anyOverdue = false
  for (var k = 0; k < totals.length; k++) if (totals[k].overdue > 0) anyOverdue = true
  return { totals: totals, main: totals.length ? totals[0] : null, otherCurrencies: Math.max(0, totals.length - 1), anyOverdue: anyOverdue, clients: rows }
}

// Drafts not issued yet, from `factum invoice list --status draft`.
function drafts(data) {
  var items = Array.isArray(data.items) ? data.items.slice(0, MAX_ROWS) : []
  var count = Math.max(items.length, int(data.total, items.length))
  var byCurrency = {}
  var totals = []
  for (var i = 0; i < items.length; i++) {
    var it = items[i] || {}
    var cur = currencyCode(it.currency)
    if (!cur) continue
    if (!byCurrency[cur]) { byCurrency[cur] = { currency: cur, total: 0 }; totals.push(byCurrency[cur]) }
    byCurrency[cur].total += Math.max(0, cents(it.total))
  }
  totals.sort(function(a, b) { return b.total - a.total })
  return { count: count, totals: totals }
}

// Hours worked and not invoiced yet, from `factum time list --unbilled`.
function unbilled(data) {
  var items = Array.isArray(data.items) ? data.items.slice(0, 5000) : []
  var total = 0
  var names = []
  var seen = {}
  for (var i = 0; i < items.length; i++) {
    var it = items[i] || {}
    if (it.invoice) continue
    var h = milliHours(it.hours)
    if (h <= 0) continue
    total += h
    var name = clean(it.client_name || it.client)
    if (name && !seen[name]) { seen[name] = true; names.push(name) }
  }
  return { hours: total / 1000, clients: names }
}

// This quarter, from `factum report period`.
function quarter(data, date) {
  var q = quarterOf(date)
  var sales = data.sales || {}
  var vat = data.vat || {}
  return {
    year: q.year,
    quarter: q.quarter,
    currency: currencyCode(data.currency),
    invoiced: cents(sales.total_base),
    collected: cents(data.collected),
    vat: cents(vat.result)
  }
}

// Everything the bar and the card show, from the raw outputs of `jobs()`.
// `outputs` maps each job key to {code, stdout}; `code` 127 means factum is not installed.
function summarize(outputs, date) {
  var out = outputs || {}
  var agingRun = out.aging || {}
  if (agingRun.code === 127) return { status: "missing" }
  var aging = answer(agingRun)
  // factum is installed but has never been used: nothing to show yet, and nothing wrong.
  if (aging.code === "no_database") return { status: "setup" }
  if (!aging.ok) return { status: "error", code: aging.code, message: aging.message }

  var s = { status: "ready", owed: owed(aging.data), drafts: null, recurringDue: 0, unbilled: null, quarter: null }

  var d = answer(out.drafts)
  if (d.ok) s.drafts = drafts(d.data)

  var r = answer(out.recurring)
  if (r.ok) s.recurringDue = Array.isArray(r.data.items) ? Math.min(r.data.items.length, MAX_ROWS) : 0

  var t = answer(out.time)
  if (t.ok) s.unbilled = unbilled(t.data)

  var p = answer(out.period)
  if (p.ok) s.quarter = quarter(p.data, date)

  return s
}

// Is there anything in "To do"?
function hasTodo(s) {
  if (!s || s.status !== "ready") return false
  return (s.drafts && s.drafts.count > 0) || s.recurringDue > 0 || (s.unbilled && s.unbilled.hours > 0)
}

// The currency symbol to write next to an amount; the code itself when it has none.
var SYMBOLS = { EUR: "€", GBP: "£", USD: "$", CHF: "CHF", SEK: "kr", NOK: "kr", DKK: "kr.", ISK: "kr", PLN: "zł", CZK: "Kč", HUF: "Ft", RON: "lei", BGN: "лв.", JPY: "¥" }

function symbol(code) {
  return SYMBOLS[code] || code
}

// The database factum uses, as factum itself decides it (see `factum help files`), so the plugin
// can watch it. `env(name)` reads an environment variable.
function databasePath(env, demo) {
  var get = function(name) { var v = env(name); return v === undefined || v === null ? "" : String(v) }
  var home = get("HOME")
  var dataDir = get("FACTUM_DATA_DIR") || (get("XDG_DATA_HOME") ? get("XDG_DATA_HOME") + "/factum" : home + "/.local/share/factum")
  if (demo || get("FACTUM_DEMO") === "1") return dataDir + "/demo/factum.db"
  return get("FACTUM_DB") || dataDir + "/factum.db"
}
