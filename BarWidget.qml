import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// factum in the Omarchy bar: what you are owed, in red when something is overdue. A click opens
// a card with who owes what and since when, what is left to do, and this quarter. Right click
// hides the amounts (for screen sharing) and shows them again.
//
// Everything comes from `factum … --json`; the plugin keeps no data of its own. It reads again
// when factum's database changes, when the card opens, and once an hour (invoices fall due as
// days pass).
//
// Change it by asking your AI, or edit it yourself. The knobs are the properties just below:
// each can also be set per widget in ~/.config/omarchy/shell.json (for example
// {"id": "talentohq.factum", "demo": true}) without touching this file.
BarWidget {
  id: root
  moduleName: "talentohq.factum"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // ── Things you can change ──────────────────────────────────────────────────────────────────
  // Use factum's sample data (`factum demo`) instead of yours: to try the plugin or show it.
  readonly property bool demo: setting("demo", false) === true
  // Minutes between reads when nothing changes (due dates move with the calendar).
  readonly property int refreshMinutes: Math.min(1440, Math.max(5, Number(setting("refreshMinutes", 60)) || 60))
  // How many clients the card lists before "and N more".
  readonly property int maxClients: Math.max(1, Number(setting("maxClients", 5)) || 5)
  // The "This quarter" block of the card.
  readonly property bool showQuarter: setting("showQuarter", true) !== false
  // ───────────────────────────────────────────────────────────────────────────────────────────

  // What the bar and the card show: Model.summarize() of what factum answered.
  property var summary: ({ status: "loading" })
  // Amounts hidden from the bar (right click). Remembered in stateFile.
  property bool amountsHidden: false
  property bool popupOpen: false

  readonly property string glyph: "\u{F0449}" // md-receipt
  readonly property bool ready: summary && summary.status === "ready"
  readonly property var main: ready ? summary.owed.main : null
  readonly property bool overdue: ready && summary.owed.anyOverdue

  function close() { popupOpen = false }

  Translations { id: tr; directory: Qt.resolvedUrl("i18n") }
  readonly property var strings: tr

  // ── Money, in the language Omarchy is set to ──
  readonly property var locale: Qt.locale(String(Commons.I18n.formatLocale || "en-US").replace("-", "_"))

  // 123456 cents, "EUR" → "1.234,56 €" (or "€1,234.56"): the locale decides where the symbol
  // goes. With whole = true, without the cents: "1.235 €".
  function money(amountCents, currency, whole) {
    var value = Number(amountCents || 0) / 100
    var sym = Model.symbol(currency)
    var text
    if (!whole) {
      text = value.toLocaleCurrencyString(root.locale, sym)
    } else {
      // The rounded amount in the same shape, without its ",00".
      var zeroCents = (0).toLocaleString(root.locale, "f", 2).slice(1)
      text = Math.round(value).toLocaleCurrencyString(root.locale, sym).replace(zeroCents, "")
    }
    // French and others group with a narrow space (U+202F) that the bar's font lacks; the
    // fallback font makes the line taller. A plain no-break space looks the same.
    return text.replace(/[\u202f\u2009]/g, "\u00a0")
  }

  // 6.25 → "6.25", 6.5 → "6.5", 6 → "6", with the language's decimal separator.
  function hours(value) {
    var h = Math.round(Number(value || 0) * 100)
    return Commons.I18n.formatNumber(h / 100, h % 100 === 0 ? 0 : (h % 10 === 0 ? 1 : 2))
  }

  // ── The bar ──
  readonly property string barText: {
    // A vertical bar has no room for an amount: the icon, red when overdue, and the tooltip.
    if (!ready || !main || amountsHidden || root.vertical) return glyph
    var text = glyph + " " + money(main.outstanding, main.currency, true)
    if (summary.owed.otherCurrencies > 0) text += " +" + summary.owed.otherCurrencies
    return text
  }

  readonly property string tooltip: {
    if (!summary || summary.status === "loading") return "factum"
    if (summary.status === "missing") return strings.t("tooltip.missing")
    if (summary.status === "error") return strings.t("tooltip.error")
    if (summary.status === "setup") return strings.t("tooltip.setup")
    if (!main) return strings.t("tooltip.nothing")
    if (amountsHidden) return strings.t("tooltip.hidden") + "\n" + strings.t("tooltip.show")
    var lines = []
    var totals = summary.owed.totals
    for (var i = 0; i < totals.length; i++) {
      var t = totals[i]
      lines.push(t.overdue > 0
        ? strings.t("tooltip.owedOverdue").arg(money(t.outstanding, t.currency)).arg(money(t.overdue, t.currency))
        : strings.t("tooltip.owed").arg(money(t.outstanding, t.currency)))
    }
    lines.push(strings.t("tooltip.hide"))
    return lines.join("\n")
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barText
    active: root.overdue
    dimmed: root.summary.status === "missing" || root.summary.status === "error"
    tooltipText: root.tooltip
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.setAmountsHidden(!root.amountsHidden)
      else if (mouseButton === Qt.MiddleButton) root.refresh()
      else {
        root.popupOpen = !root.popupOpen
        if (root.popupOpen) root.refresh()
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(330))
    contentHeight: popup.fittedContentHeight(card.implicitHeight)

    Card {
      id: card
      width: parent.width
      summary: root.summary
      strings: root.strings
      widget: root
      maxClients: root.maxClients
      showQuarter: root.showQuarter
      onOpenFactum: function(invoice) {
        root.close()
        root.openFactum(invoice)
      }
    }
  }

  // Opens the window, on an invoice if one is given, or brings it forward if it is already open.
  // The invoice is checked by Model.invoiceId and passed as one argument, never through a shell.
  // --db names the database the bar reads, so the window shows the same one.
  function openFactum(invoice) {
    var id = Model.invoiceId(invoice)
    Util.execArgv(["omarchy-launch-or-focus", "^factum$", "--", "uwsm-app", "--", "factum", "--db", root.databasePath, "open"]
      .concat(id ? [id] : []))
  }

  // ── One reader for every monitor ──
  // The bar makes one widget per monitor. Only the first reads factum and watches the database;
  // it hands what it read to the others. Otherwise each would read, and see the others' reads as
  // database changes.
  function peers() {
    var list = root.bar && typeof root.bar.moduleWidgets === "function" ? root.bar.moduleWidgets(root.moduleName) : []
    var alive = []
    for (var i = 0; i < (list ? list.length : 0); i++) if (list[i] && typeof list[i].refresh === "function") alive.push(list[i])
    return alive.length ? alive : [root]
  }

  function leader() { return peers()[0] }

  // ── Reading from factum ──
  // One command at a time, in Model.jobs() order. Each result is kept as {code, stdout} and
  // Model.summarize() turns them into `summary`.
  property var queue: []
  property var outputs: ({})
  property var currentJob: null
  property bool fetching: false
  property bool fetchAgain: false
  // Our own reads open the database too (factum creates and removes its -wal file), so changes
  // seen while reading, and just after, are ours and ignored.
  property real quietUntil: 0

  function refresh() {
    var first = leader()
    if (first !== root) { first.refresh(); return }
    if (fetching) { fetchAgain = true; return }
    fetching = true
    outputs = ({})
    queue = Model.jobs(new Date())
    runNext()
  }

  function runNext() {
    if (queue.length === 0) { finish(); return }
    currentJob = queue.shift()
    // `env` reports a missing factum as exit code 127 instead of failing to start.
    lines = []
    received = 0
    tooLarge = false
    proc.command = ["env", "factum", "--json"].concat(root.demo ? ["--demo"] : []).concat(currentJob.args)
    proc.running = true
  }

  function finish() {
    var result = Model.summarize(outputs, new Date())
    var all = peers()
    for (var i = 0; i < all.length; i++) all[i].summary = result
    fetching = false
    quietUntil = Date.now() + 1500
    if (fetchAgain) { fetchAgain = false; Qt.callLater(refresh) }
  }

  // What the current command has printed so far, line by line. The cap is applied while reading:
  // an answer larger than Model.MAX_OUTPUT stops the command and is never held whole in memory.
  property var lines: []
  property int received: 0
  property bool tooLarge: false

  Process {
    id: proc
    stdout: SplitParser {
      onRead: function(line) {
        if (root.tooLarge) return
        root.received += line.length + 1
        if (root.received > Model.MAX_OUTPUT) {
          root.tooLarge = true
          root.lines = []
          proc.running = false
          return
        }
        root.lines.push(line)
      }
    }
    onExited: function(exitCode) {
      var job = root.currentJob
      var run = { code: exitCode, stdout: root.tooLarge ? "" : root.lines.join("\n"), tooLarge: root.tooLarge }
      root.lines = []
      root.outputs[job.key] = run
      // Without factum, or with an error in the main command, there is nothing more to ask.
      if (job.key === "aging" && (exitCode === 127 || !Model.answer(run).ok)) root.queue = []
      root.runNext()
    }
  }

  // ── When to read ──
  // Qt.callLater runs it once even when both ask in the same moment (the bar gives the widget
  // its settings right after creating it).
  Component.onCompleted: {
    loadState()
    Qt.callLater(start)
  }

  // Switching between your data and the sample data while running (shell.json).
  property bool started: false
  onDemoChanged: if (started) Qt.callLater(refresh)

  // A widget on another monitor takes what the reader already has, or gets it when the reader
  // finishes; only the reader asks factum.
  function start() {
    started = true
    var first = leader()
    if (first === root) refresh()
    else if (first.summary && first.summary.status !== "loading") summary = first.summary
  }

  Timer {
    interval: root.refreshMinutes * 60 * 1000
    running: true
    repeat: true
    onTriggered: if (root.leader() === root) root.refresh()
  }

  // A change to the database (from the window, the CLI or your agent) reads again, once things
  // settle. Both the file and its -wal are watched: the window writes to the -wal while it stays
  // open. Nothing reads them: watching does not load them.
  readonly property string databasePath: Model.databasePath(function(name) { return Quickshell.env(name) }, root.demo)

  // Our reads never change factum.db itself, so a change there is always real. They do create
  // and remove the -wal, so a -wal change while reading, or just after, is taken as ours.
  function databaseChanged(walOnly) {
    var first = leader()
    if (first !== root) { first.databaseChanged(walOnly); return }
    if (walOnly && (root.fetching || Date.now() < root.quietUntil)) return
    if (root.fetching) { root.fetchAgain = true; return }
    settle.restart()
  }

  Timer {
    id: settle
    interval: 800
    onTriggered: root.refresh()
  }

  FileView {
    path: root.databasePath
    watchChanges: true
    preload: false
    printErrors: false
    onFileChanged: root.databaseChanged(false)
  }

  FileView {
    path: root.databasePath + "-wal"
    watchChanges: true
    preload: false
    printErrors: false
    onFileChanged: root.databaseChanged(true)
  }

  // ── Hidden amounts, remembered ──
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/factum"

  function setAmountsHidden(hidden) {
    var all = peers()
    for (var i = 0; i < all.length; i++) all[i].amountsHidden = hidden
    saveState.command = ["mkdir", "-p", root.stateDir]
    saveState.running = true
  }

  Process {
    id: saveState
    onExited: stateFile.setText(JSON.stringify({ amountsHidden: root.amountsHidden }) + "\n")
  }

  FileView {
    id: stateFile
    path: root.stateDir + "/omarchy-bar.json"
    printErrors: false
    preload: false
    blockLoading: true
  }

  // Read once when the widget starts (a small local file, read synchronously).
  function loadState() {
    stateFile.reload()
    try { root.amountsHidden = JSON.parse(stateFile.text() || "{}").amountsHidden === true } catch (e) {}
  }
}
