import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The card that opens from the bar: who owes you, what is left to do, and this quarter.
// It only shows `summary` (see Model.summarize); BarWidget.qml reads factum and opens things.
Column {
  id: root

  property var summary: ({ status: "loading" })
  property var strings: null
  // The bar widget, for money() and hours(), which follow Omarchy's language.
  property var widget: null
  property int maxClients: 5
  property bool showQuarter: true

  // Open factum, on this invoice when it is not "".
  signal openFactum(string invoice)

  readonly property bool ready: summary && summary.status === "ready"
  readonly property color textColor: Commons.Color.popups.text
  readonly property color urgentColor: Commons.Color.urgent
  readonly property real mutedOpacity: 0.62
  readonly property string installUrl: "https://github.com/talentohq/factum-plugin#install"

  spacing: Style.space(8)

  function t(key) { return strings ? strings.t(key) : key }
  function tn(key, n) { return strings ? strings.tn(key, n) : key }
  function money(c, cur, whole) { return widget ? widget.money(c, cur, whole) : String(c / 100) + " " + cur }
  function number(n) { return Commons.I18n.formatNumber(n) }

  // "101 days late", "due today", "due in 5 days".
  function when(days) {
    if (days > 0) return tn("card.daysLate", days).arg(number(days))
    if (days === 0) return t("card.dueToday")
    return tn("card.dueIn", -days).arg(number(-days))
  }

  // All text the card shows is plain text: client names come from your data.
  component Label: Text {
    textFormat: Text.PlainText
    color: root.textColor
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
    maximumLineCount: 1
  }

  component Section: PanelSectionHeader {
    foreground: root.textColor
    font.capitalization: Font.AllUppercase
    font.letterSpacing: 0.6
  }

  // A line that opens factum when clicked: the hover fill shows it can be.
  component Row2: Item {
    id: line
    property string invoice: ""
    property bool clickable: true
    default property alias content: holder.data
    width: root.width
    implicitHeight: holder.childrenRect.height + Style.space(6)

    Rectangle {
      anchors.fill: parent
      anchors.leftMargin: -Style.space(6)
      anchors.rightMargin: -Style.space(6)
      radius: Style.cornerRadius
      color: Style.hoverFillFor(root.textColor, Commons.Color.accent)
      visible: line.clickable && hover.hovered
    }
    Item {
      id: holder
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      height: childrenRect.height
    }
    HoverHandler { id: hover; cursorShape: line.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor }
    TapHandler { enabled: line.clickable; onTapped: root.openFactum(line.invoice) }
  }

  // A label on the left and an amount on the right, on one line.
  component Pair: Item {
    property string leftText: ""
    property string rightText: ""
    property color rightColor: root.textColor
    property real leftOpacity: 1
    property bool strong: false
    width: parent ? parent.width : root.width
    height: Math.max(leftLabel.implicitHeight, rightLabel.implicitHeight)
    Label {
      id: leftLabel
      anchors.left: parent.left
      anchors.right: rightLabel.left
      anchors.rightMargin: Style.space(12)
      text: parent.leftText
      opacity: parent.leftOpacity
      font.bold: parent.strong
    }
    Label {
      id: rightLabel
      anchors.right: parent.right
      text: parent.rightText
      color: parent.rightColor
      font.bold: parent.strong
      elide: Text.ElideNone
    }
  }

  // ── Header ──
  Item {
    width: root.width
    height: title.implicitHeight
    Label {
      id: title
      text: "factum"
      font.pixelSize: Style.font.subtitle
      font.bold: true
    }
    Label {
      anchors.right: parent.right
      anchors.verticalCenter: title.verticalCenter
      visible: root.widget && root.widget.demo
      text: root.t("card.demo")
      font.pixelSize: Style.font.caption
      opacity: root.mutedOpacity
    }
  }

  // ── Not ready: loading, no factum, or an error ──
  Label {
    visible: root.summary.status === "loading"
    text: root.t("card.loading")
    opacity: root.mutedOpacity
  }

  Column {
    visible: root.summary.status === "missing"
    width: root.width
    spacing: Style.space(6)
    Label { text: root.t("card.missingTitle"); font.bold: true }
    Label {
      width: root.width
      text: root.t("card.missingBody")
      wrapMode: Text.WordWrap
      maximumLineCount: 4
      opacity: root.mutedOpacity
    }
  }

  Column {
    visible: root.summary.status === "setup"
    width: root.width
    spacing: Style.space(6)
    Label { text: root.t("card.setupTitle"); font.bold: true }
    Label {
      width: root.width
      text: root.t("card.setupBody")
      wrapMode: Text.WordWrap
      maximumLineCount: 4
      opacity: root.mutedOpacity
    }
  }

  Column {
    visible: root.summary.status === "error"
    width: root.width
    spacing: Style.space(6)
    Label { text: root.t("card.errorTitle"); font.bold: true; color: root.urgentColor }
    Label {
      width: root.width
      text: root.summary.message || root.summary.code || ""
      wrapMode: Text.WrapAtWordBoundaryOrAnywhere
      maximumLineCount: 4
      opacity: root.mutedOpacity
    }
  }

  // ── You are owed ──
  Column {
    visible: root.ready
    width: root.width
    spacing: Style.space(4)

    PanelSeparator { foreground: root.textColor }
    Section { text: root.t("card.owed") }

    Repeater {
      model: root.ready ? root.summary.owed.totals : []
      delegate: Column {
        required property var modelData
        width: root.width
        spacing: Style.space(2)
        Pair {
          leftText: root.tn("card.invoices", modelData.invoices).arg(root.number(modelData.invoices))
          leftOpacity: root.mutedOpacity
          rightText: root.money(modelData.outstanding, modelData.currency)
          strong: true
        }
        Pair {
          visible: modelData.overdue > 0
          leftText: root.t("card.overdueLabel")
          leftOpacity: root.mutedOpacity
          rightText: root.money(modelData.overdue, modelData.currency)
          rightColor: root.urgentColor
        }
      }
    }

    Label {
      visible: root.ready && root.summary.owed.totals.length === 0
      text: root.t("card.nothingOwed")
      opacity: root.mutedOpacity
    }

    Item { width: 1; height: Style.space(2); visible: root.ready && root.summary.owed.clients.length > 0 }

    Repeater {
      model: root.ready ? root.summary.owed.clients.slice(0, root.maxClients) : []
      delegate: Row2 {
        required property var modelData
        invoice: modelData.invoice
        Column {
          width: parent.width
          spacing: Style.space(1)
          Pair {
            leftText: modelData.name
            rightText: root.money(modelData.outstanding, modelData.currency, true)
          }
          Label {
            width: parent.width
            text: root.when(modelData.days)
              + (modelData.invoices > 1 ? " · " + root.tn("card.invoices", modelData.invoices).arg(root.number(modelData.invoices)) : "")
            font.pixelSize: Style.font.bodySmall
            color: modelData.days > 0 ? root.urgentColor : root.textColor
            opacity: modelData.days > 0 ? 1 : root.mutedOpacity
          }
        }
      }
    }

    Label {
      readonly property int rest: root.ready ? root.summary.owed.clients.length - root.maxClients : 0
      visible: rest > 0
      text: root.tn("card.more", rest).arg(root.number(rest))
      font.pixelSize: Style.font.bodySmall
      opacity: root.mutedOpacity
    }
  }

  // ── To do ──
  Column {
    visible: root.ready
    width: root.width
    spacing: Style.space(4)

    PanelSeparator { foreground: root.textColor }
    Section { text: root.t("card.todo") }

    Row2 {
      visible: root.ready && root.summary.drafts !== null && root.summary.drafts.count > 0
      Pair {
        leftText: root.ready && root.summary.drafts ? root.tn("card.drafts", root.summary.drafts.count).arg(root.number(root.summary.drafts.count)) : ""
        rightText: root.ready && root.summary.drafts && root.summary.drafts.totals.length
          ? root.money(root.summary.drafts.totals[0].total, root.summary.drafts.totals[0].currency, true)
            + (root.summary.drafts.totals.length > 1 ? " +" + (root.summary.drafts.totals.length - 1) : "")
          : ""
      }
    }

    Row2 {
      visible: root.ready && root.summary.recurringDue > 0
      Pair {
        leftText: root.ready ? root.tn("card.recurring", root.summary.recurringDue).arg(root.number(root.summary.recurringDue)) : ""
      }
    }

    Row2 {
      visible: root.ready && root.summary.unbilled !== null && root.summary.unbilled.hours > 0
      Column {
        width: parent.width
        spacing: Style.space(1)
        Pair {
          leftText: root.t("card.hours")
          rightText: root.ready && root.summary.unbilled && root.widget ? root.widget.hours(root.summary.unbilled.hours) + " h" : ""
        }
        Label {
          width: parent.width
          readonly property var names: root.ready && root.summary.unbilled ? root.summary.unbilled.clients : []
          visible: names.length > 0
          text: names.length === 1 ? names[0]
            : names.length > 1 ? root.tn("card.nameAndMore", names.length - 1).replace("%2", function() { return root.number(names.length - 1) }).replace("%1", function() { return names[0] }) : ""
          font.pixelSize: Style.font.bodySmall
          opacity: root.mutedOpacity
        }
      }
    }

    Label {
      visible: root.ready && !Model.hasTodo(root.summary)
      text: root.t("card.nothingTodo")
      opacity: root.mutedOpacity
    }
  }

  // ── This quarter ──
  Column {
    visible: root.ready && root.showQuarter && root.summary.quarter !== null
    width: root.width
    spacing: Style.space(4)

    readonly property var q: root.ready && root.summary.quarter ? root.summary.quarter : null

    PanelSeparator { foreground: root.textColor }
    Section { text: parent.q ? root.t("card.quarter").arg(parent.q.quarter).arg(parent.q.year) : "" }

    Pair {
      leftText: root.t("card.invoiced")
      leftOpacity: root.mutedOpacity
      rightText: parent.q ? root.money(parent.q.invoiced, parent.q.currency, true) : ""
    }
    Pair {
      leftText: root.t("card.collected")
      leftOpacity: root.mutedOpacity
      rightText: parent.q ? root.money(parent.q.collected, parent.q.currency, true) : ""
    }
    Pair {
      leftText: parent.q && parent.q.vat < 0 ? root.t("card.vatBack") : root.t("card.vat")
      leftOpacity: root.mutedOpacity
      rightText: parent.q ? root.money(Math.abs(parent.q.vat), parent.q.currency, true) : ""
    }
  }

  // ── Actions ──
  PanelSeparator { foreground: root.textColor; visible: root.summary.status !== "loading" }

  Button {
    visible: root.summary.status !== "loading"
    width: root.width
    bordered: true
    foreground: root.textColor
    text: root.summary.status === "missing" ? root.t("card.howToInstall") : root.t("card.open")
    onClicked: {
      if (root.summary.status === "missing") {
        if (root.widget) root.widget.close()
        Util.execArgv(["xdg-open", root.installUrl])
      } else {
        root.openFactum("")
      }
    }
  }
}
