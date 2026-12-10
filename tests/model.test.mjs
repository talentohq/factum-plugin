// Tests for Model.js, the plugin's logic, under node: `node --test tests/`.
// Model.js is a QML JavaScript file (no exports), so it is run in a sandbox and its functions
// are read from there.
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const here = new URL(".", import.meta.url)
const M = vm.createContext({})
vm.runInContext(readFileSync(new URL("../Model.js", here), "utf8"), M)

const fixture = (name) => {
  const out = {}
  for (const key of ["aging", "drafts", "recurring", "time", "period"]) {
    try {
      out[key] = { code: 0, stdout: readFileSync(new URL(`fixtures/${name}/${key}.json`, here), "utf8") }
    } catch {}
  }
  return out
}
const DATE = new Date(2026, 11, 9)
// Objects made inside the sandbox have its prototypes: compare them as plain data.
const plain = (x) => JSON.parse(JSON.stringify(x))
const summarize = (outputs) => plain(M.summarize(outputs, DATE))

test("cents reads factum's decimals exactly", () => {
  assert.equal(M.cents("1234.56"), 123456)
  assert.equal(M.cents("0.1"), 10)
  assert.equal(M.cents("15400"), 1540000)
  assert.equal(M.cents("-240.00"), -24000)
  for (const bad of ["", null, undefined, "1e5", "12,50", "abc", "1.234", " "]) assert.equal(M.cents(bad), 0, String(bad))
})

test("hours keep factum's three decimals", () => {
  assert.equal(M.milliHours("1.125"), 1125)
  assert.equal(M.milliHours("0.333"), 333)
  assert.equal(M.milliHours("2.5"), 2500)
  assert.equal(M.milliHours("3"), 3000)
  for (const bad of ["", "-1", "1.2345", "1,5", "x"]) assert.equal(M.milliHours(bad), 0, bad)
  const time = { ok: true, data: { items: [{ hours: "1.125", client_name: "A" }, { hours: "0.333", client_name: "B" }] } }
  const aging = { ok: true, data: { totals: [], invoices: [] } }
  const s = summarize({ aging: { code: 0, stdout: JSON.stringify(aging) }, time: { code: 0, stdout: JSON.stringify(time) } })
  assert.equal(s.unbilled.hours, 1.458)
  assert.deepEqual(s.unbilled.clients, ["A", "B"])
})

test("clean leaves one plain, short line", () => {
  assert.equal(M.clean("Delta\nSL\u0007"), "Delta SL")
  assert.equal(M.clean("a b c"), "a b c")
  assert.equal(M.clean("x".repeat(100)).length, 60)
  assert.ok(M.clean("x".repeat(100)).endsWith("…"))
  // Markup is kept as text: the card shows it with Text.PlainText, never as rich text.
  assert.equal(M.clean("<b>Bold</b>"), "<b>Bold</b>")
})

test("invoiceId only lets through what can be one argument to factum open", () => {
  assert.equal(M.invoiceId("2026-045"), "2026-045")
  assert.equal(M.invoiceId("F/2026/7"), "F/2026/7")
  for (const bad of ["--db=/etc/passwd", "-x", "a b", "$(id)", "x;rm", "", null, "a".repeat(41)]) assert.equal(M.invoiceId(bad), "", String(bad))
})

test("envelope never throws and keeps factum's error", () => {
  assert.equal(M.envelope("").code, "no_output")
  assert.equal(M.envelope("not json").code, "bad_json")
  assert.equal(M.envelope("null").code, "bad_json")
  assert.equal(M.envelope("x".repeat(5 * 1024 * 1024)).code, "too_large")
  const e = M.envelope(JSON.stringify({ ok: false, error: { code: "database_locked", message: "Busy" } }))
  assert.deepEqual([e.ok, e.code, e.message], [false, "database_locked", "Busy"])
})

test("jobs ask for this quarter", () => {
  const jobs = plain(M.jobs(DATE))
  assert.deepEqual(jobs.map((j) => j.key), ["aging", "drafts", "recurring", "time", "period"])
  assert.deepEqual(jobs[4].args, ["report", "period", "2026-Q4"])
  assert.equal(M.quarterOf(new Date(2027, 0, 1)).period, "2027-Q1")
  assert.equal(M.quarterOf(new Date(2027, 5, 30)).period, "2027-Q2")
})

test("a missing factum and an error are told apart", () => {
  assert.equal(summarize({ aging: { code: 127, stdout: "" } }).status, "missing")
  const err = summarize(fixture("error"))
  assert.equal(err.status, "error")
  assert.equal(err.code, "database_locked")
  assert.equal(summarize({}).status, "error")
})

test("factum installed but never used is a start, not an error", () => {
  assert.equal(summarize(fixture("setup")).status, "setup")
})

test("nothing owed, nothing to do", () => {
  const s = summarize(fixture("empty"))
  assert.equal(s.status, "ready")
  assert.equal(s.owed.main, null)
  assert.equal(s.owed.anyOverdue, false)
  assert.equal(M.hasTodo(s), false)
  assert.equal(s.quarter.invoiced, 0)
})

test("several currencies, clients and to-dos", () => {
  const s = summarize(fixture("mixed"))
  // EUR has the most invoices, so it is the one in the bar; GBP is the "+1".
  assert.equal(s.owed.main.currency, "EUR")
  assert.equal(s.owed.main.outstanding, 655050)
  assert.equal(s.owed.otherCurrencies, 1)
  assert.equal(s.owed.anyOverdue, false)
  // One row per client and currency, the soonest due first; the client's two invoices add up.
  const nord = s.owed.clients.find((c) => c.name === "Nordlicht GmbH")
  assert.deepEqual([nord.outstanding, nord.invoices, nord.days, nord.invoice], [200000, 2, -3, "2026-101"])
  assert.equal(s.owed.clients[0].days, 0)
  assert.ok(s.owed.clients.some((c) => c.name === "Delta SL"))
  assert.equal(s.drafts.count, 3)
  assert.deepEqual(s.drafts.totals[0], { currency: "EUR", total: 125000 })
  assert.equal(s.recurringDue, 2)
  assert.equal(s.unbilled.hours, 6.25)
  assert.deepEqual(s.unbilled.clients, ["Nordlicht GmbH", "Alfa SL", "Beta SL"])
  assert.equal(s.quarter.vat, -24000)
  assert.equal(M.hasTodo(s), true)
})

test("the most overdue invoice is the one a row opens", () => {
  const inv = (id, days) => ({ id, client: "c", client_name: "C", currency: "EUR", outstanding: "10.00", days_overdue: days })
  const aging = { ok: true, data: { totals: [{ currency: "EUR", outstanding: "30.00", overdue: "20.00", invoices: 3 }], invoices: [inv("A", 5), inv("B", 40), inv("C", -2)] } }
  const s = summarize({ aging: { code: 0, stdout: JSON.stringify(aging) } })
  assert.deepEqual([s.owed.clients[0].days, s.owed.clients[0].invoice, s.owed.clients[0].overdue], [40, "B", 2000])
  assert.equal(s.owed.anyOverdue, true)
  // The other blocks are left out when their commands fail.
  assert.equal(s.drafts, null)
  assert.equal(s.quarter, null)
})

test("bad data is dropped, not shown", () => {
  const aging = { ok: true, data: {
    totals: [{ currency: "<script>", outstanding: "10.00", invoices: 1 }, { currency: "EUR", outstanding: "abc", invoices: 1 }],
    invoices: [{ id: "x", client_name: "X", currency: "eu", outstanding: "1.00", days_overdue: 3 }, "nonsense", null] } }
  const s = summarize({ aging: { code: 0, stdout: JSON.stringify(aging) } })
  assert.equal(s.status, "ready")
  assert.equal(s.owed.totals.length, 0)
  assert.equal(s.owed.clients.length, 0)
})

test("factum's database path follows factum's own rules", () => {
  const env = (vars) => (name) => vars[name]
  assert.equal(M.databasePath(env({ HOME: "/h" }), false), "/h/.local/share/factum/factum.db")
  assert.equal(M.databasePath(env({ HOME: "/h" }), true), "/h/.local/share/factum/demo/factum.db")
  assert.equal(M.databasePath(env({ HOME: "/h", XDG_DATA_HOME: "/x" }), false), "/x/factum/factum.db")
  assert.equal(M.databasePath(env({ HOME: "/h", FACTUM_DATA_DIR: "/d", XDG_DATA_HOME: "/x" }), false), "/d/factum.db")
  assert.equal(M.databasePath(env({ HOME: "/h", FACTUM_DB: "/db/f.db" }), false), "/db/f.db")
  assert.equal(M.databasePath(env({ HOME: "/h", FACTUM_DB: "/db/f.db", FACTUM_DEMO: "1" }), false), "/h/.local/share/factum/demo/factum.db")
})

test("every language has the same strings as English", () => {
  const en = Object.keys(JSON.parse(readFileSync(new URL("../i18n/en.json", here)))).sort()
  for (const lang of ["es", "de", "fr", "it", "nl", "pl", "pt"]) {
    const keys = Object.keys(JSON.parse(readFileSync(new URL(`../i18n/${lang}.json`, here)))).sort()
    assert.deepEqual(keys, en, lang)
  }
})

test("an answer cut off for being too large is an error, not an empty answer", () => {
  assert.equal(M.answer({ code: -1, stdout: "", tooLarge: true }).code, "too_large")
  assert.equal(M.answer({ code: 0, stdout: '{"ok": true, "data": {}}' }).ok, true)
  const s = summarize({ aging: { code: 143, stdout: "", tooLarge: true } })
  assert.equal(s.status, "error")
  assert.equal(s.code, "too_large")
})

test("the cap counts UTF-8 bytes, not characters", () => {
  const max = M.MAX_OUTPUT
  assert.equal(M.overCap("a".repeat(max)), false)
  assert.equal(M.overCap("a".repeat(max + 1)), true)
  assert.equal(M.overCap("€".repeat(Math.floor(max / 3))), false)
  assert.equal(M.overCap("€".repeat(Math.floor(max / 3) + 1)), true)
  assert.equal(M.envelope("€".repeat(Math.floor(max / 3) + 1)).code, "too_large")
})
