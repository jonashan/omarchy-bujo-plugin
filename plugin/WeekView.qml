import QtQuick
import qs.Commons

// A week as seven columns, Monday first — planning by putting a card on a day.
//
// Dropping a card on another day is `bujo move`, nothing new: the origin keeps
// its `[>]` record and the target gets the open copy, so the board is one more
// view over the files and the files still say what happened. Only open cards
// drag; a `[>]` already points somewhere, and moving it again would orphan the
// copy it left — taking it back is `m`, which is the toggle.
//
// The drag is a ghost owned by this item rather than the card itself: a card
// lives in its day's Repeater, and every column is drawn after the last, so a
// card dragged rightwards would slide under its neighbours.
Item {
  id: root

  property date weekStart: new Date()   // a Monday
  property date today: new Date()
  property var rows: []                 // `bujo list --week --json`
  property int cursorCol: 0
  property int cursorRow: 0

  // While a drag is up the panel holds its refresh: reassigning `rows`
  // rebuilds every card, the pressed one included, and the drag dies with it.
  readonly property bool dragging: dragRow !== null
  property var dragRow: null
  property int dropCol: -1
  property point dragPos: Qt.point(0, 0)

  signal moveRequested(var row, string day)

  readonly property color fg: Color.popups.text
  readonly property color dim: Util.alpha(Color.popups.text, 0.38)
  readonly property color labelColor: Qt.darker(Color.popups.text, 1.4)
  readonly property color selBackground: Util.alpha(Color.popups.text, 0.08)

  readonly property int gap: Style.space(4)
  readonly property real colWidth: (width - gap * 6) / 7

  function dayAt(col) {
    var d = new Date(root.weekStart)
    d.setDate(d.getDate() + col)
    return d
  }

  function iso(d) { return Qt.formatDate(d, "yyyy-MM-dd") }

  readonly property var columns: {
    var out = [[], [], [], [], [], [], []]
    for (var c = 0; c < 7; c++) {
      var want = iso(dayAt(c))
      out[c] = root.rows.filter(function (r) { return r.day === want })
    }
    return out
  }

  readonly property var currentRow: {
    var col = root.columns[root.cursorCol] || []
    return root.cursorRow >= 0 && root.cursorRow < col.length ? col[root.cursorRow] : null
  }

  // A rescan or a move can shorten the column under the cursor.
  onColumnsChanged: clampCursor()
  function clampCursor() {
    var n = (root.columns[root.cursorCol] || []).length
    root.cursorRow = Math.max(0, Math.min(root.cursorRow, n - 1))
  }

  function moveCursor(dx, dy) {
    root.cursorCol = Math.max(0, Math.min(6, root.cursorCol + dx))
    root.cursorRow += dy
    clampCursor()
  }

  // The keyboard's drag: the card under the cursor goes one day over, and the
  // cursor goes with it — to the bottom, which is where append_to_section puts it.
  function shove(dx) {
    var row = root.currentRow
    var col = root.cursorCol + dx
    if (!row || row.status !== " " || col < 0 || col > 6) return
    root.cursorCol = col
    root.cursorRow = root.columns[col].length
    root.moveRequested(row, iso(dayAt(col)))
  }

  function colAt(x) {
    return Math.max(0, Math.min(6, Math.floor(x / (root.colWidth + root.gap))))
  }

  function isToday(d) { return iso(d) === iso(root.today) }

  function isPast(d) { return iso(d) < iso(root.today) }

  // A card has no room for a link, so [[note|alias]] reads as its alias.
  function label(row) {
    var t = row.clean && row.clean.length > 0 ? row.clean : row.text
    return t.replace(/\[\[([^\]|]*)\|?([^\]]*)\]\]/g, function (m, a, b) { return b || a })
  }

  implicitHeight: board.implicitHeight

  Row {
    id: board
    width: parent.width
    spacing: root.gap

    Repeater {
      model: 7

      Column {
        id: dayCol
        required property int index

        readonly property date day: root.dayAt(index)
        readonly property var cards: root.columns[index] || []
        readonly property int openCount: cards.filter(function (r) { return r.status === " " }).length

        width: root.colWidth
        spacing: Style.space(2)

        // The header is the drop target's face: it lights while a card hovers.
        Rectangle {
          width: parent.width
          height: dayLabel.implicitHeight + Style.space(8)
          color: root.dragging && root.dropCol === dayCol.index ? root.selBackground : "transparent"

          Text {
            id: dayLabel
            anchors.left: parent.left
            anchors.leftMargin: Style.space(3)
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatDate(dayCol.day, "ddd d")
            color: root.isToday(dayCol.day) ? Color.accent : root.labelColor
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          // Owed on a day already gone is the one thing that should bother you.
          Text {
            anchors.right: parent.right
            anchors.rightMargin: Style.space(3)
            anchors.baseline: dayLabel.baseline
            visible: dayCol.openCount > 0
            text: dayCol.openCount
            color: root.isPast(dayCol.day) ? Color.urgent : root.labelColor
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }
        }

        Rectangle {
          width: parent.width
          height: 1
          color: root.isToday(dayCol.day) ? Color.accent : Util.alpha(Color.popups.text, 0.12)
        }

        Repeater {
          model: dayCol.cards

          Item {
            id: card
            required property var modelData
            required property int index

            readonly property bool hasCursor: dayCol.index === root.cursorCol && index === root.cursorRow
            readonly property bool movable: modelData.status === " "
            readonly property bool lifted: root.dragRow !== null && root.dragRow.ref === modelData.ref

            width: dayCol.width
            height: cardText.implicitHeight + Style.space(8)
            opacity: card.lifted ? 0.3 : 1

            Rectangle {
              anchors.fill: parent
              color: card.hasCursor ? root.selBackground : "transparent"
            }

            StatusMark {
              id: mark
              x: Style.space(3)
              y: Style.space(4) + (Style.font.bodySmall * 1.3 - height) / 2
              status: card.modelData.status
              size: Math.round(Style.font.bodySmall * 1.1)
              stroke: card.hasCursor ? Color.accent : root.dim
            }

            Text {
              id: cardText
              anchors.left: mark.right
              anchors.leftMargin: Style.space(6)
              anchors.right: parent.right
              anchors.rightMargin: Style.space(3)
              y: Style.space(4)
              wrapMode: Text.Wrap
              maximumLineCount: 3
              elide: Text.ElideRight
              text: root.label(card.modelData)
              color: card.hasCursor ? Color.accent : (card.movable ? root.fg : root.dim)
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.strikeout: card.modelData.status === "-"
            }

            MouseArea {
              anchors.fill: parent
              preventStealing: true
              cursorShape: card.movable ? (root.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.ArrowCursor

              property point pressAt

              onPressed: function (mouse) {
                pressAt = Qt.point(mouse.x, mouse.y)
                root.cursorCol = dayCol.index
                root.cursorRow = card.index
              }
              onPositionChanged: function (mouse) {
                if (!card.movable) return
                if (!root.dragging && Math.abs(mouse.x - pressAt.x) + Math.abs(mouse.y - pressAt.y) < Style.space(6)) return
                var p = mapToItem(root, mouse.x, mouse.y)
                root.dragRow = card.modelData
                root.dragPos = p
                root.dropCol = root.colAt(p.x)
              }
              onReleased: root.finishDrag()
              onCanceled: { root.dragRow = null; root.dropCol = -1 }
            }
          }
        }

        Text {
          visible: dayCol.cards.length === 0
          leftPadding: Style.space(3)
          text: "·"
          color: root.dim
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }

  function finishDrag() {
    var row = root.dragRow
    var col = root.dropCol
    root.dragRow = null
    root.dropCol = -1
    if (!row || col < 0 || iso(dayAt(col)) === row.day) return
    root.cursorCol = col
    root.cursorRow = root.columns[col].length
    root.moveRequested(row, iso(dayAt(col)))
  }

  // The card in flight, drawn above every column.
  Rectangle {
    z: 10
    visible: root.dragging
    width: root.colWidth
    height: ghostText.implicitHeight + Style.space(8)
    x: root.dragPos.x - width / 2
    y: root.dragPos.y - height / 2
    color: Color.popups.background
    border.width: 1
    border.color: Color.accent

    Text {
      id: ghostText
      anchors.fill: parent
      anchors.margins: Style.space(4)
      wrapMode: Text.Wrap
      maximumLineCount: 3
      elide: Text.ElideRight
      text: root.dragRow ? root.label(root.dragRow) : ""
      color: Color.accent
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
  }
}
