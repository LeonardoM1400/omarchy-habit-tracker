import QtQuick
import Quickshell
import qs.Commons
import qs.Ui
import "Model.js" as Model

// 30-day history panel: one row per habit with a rolling strip of squares
// (oldest left, today right), the 30-day count and the current streak.
// Only today and yesterday can be toggled (click, or arrow keys + Enter);
// older days are read-only history.
//
// Holds no data of its own: everything is read from and written through
// the bar widget (hostWidget), which owns the markdown file.
Panel {
  id: root
  moduleName: Model.PLUGIN_ID
  ipcTarget: Model.PLUGIN_ID
  manageIpc: false

  property var anchorItem: null
  // The bar tracks the widget mounted in its slot (BarWidget.qml), not this
  // nested panel, so that widget is what identifies this panel to the bar.
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  readonly property var habits: hostWidget ? hostWidget.habits : []
  readonly property date today: hostWidget ? hostWidget.today : new Date()
  readonly property string startKey: hostWidget ? hostWidget.startKey : ""
  readonly property var days: Model.windowDays(root.today, Model.HISTORY_DAYS, root.startKey)
  readonly property int todayIndex: root.days.indexOf(Model.dateKey(root.today))
  readonly property bool fromStart: root.startKey !== "" && root.days[0] === root.startKey

  readonly property color fg: root.bar ? root.bar.foreground : Color.foreground
  readonly property string fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
  readonly property int cell: Style.space(12)
  readonly property int gap: Style.space(3)
  readonly property int nameWidth: Style.space(92)

  // Keyboard cursor; starts on today for the first habit.
  property int cursorRow: 0
  property int cursorCol: root.todayIndex
  property bool keyboardUsed: false
  // Hovered (or keyboard-selected) square, described in the footer.
  property string hoverHabit: ""
  property string hoverKey: ""

  function isDone(habit, key) { return hostWidget ? hostWidget.isDone(habit, key) : false }

  // Only today and yesterday can be changed here; older days are history.
  // (Hand-edit Habits.md if an older day really needs fixing.)
  readonly property int editableDays: 2
  function isEditable(key) {
    var i = root.days.indexOf(key)
    return i !== -1 && i <= root.todayIndex && i > root.todayIndex - root.editableDays
  }
  function isFuture(key) { return root.days.indexOf(key) > root.todayIndex }

  function toggleDay(habit, key) {
    if (hostWidget && root.isEditable(key)) hostWidget.toggleHabit(habit, key)
  }

  function describe(habit, key) {
    if (!habit || !key) return ""
    var d = Model.parseKey(key)
    var label = key === Model.dateKey(root.today) ? "Today"
      : Qt.formatDate(d, "ddd d MMM")
    if (root.isFuture(key)) return habit + " · " + label + " · upcoming"
    return habit + " · " + label + " · " + (root.isDone(habit, key) ? "done" : "not done")
      + (root.isEditable(key) ? "" : " · read-only")
  }

  function moveCursor(dx, dy) {
    if (root.habits.length === 0) return
    root.keyboardUsed = true
    root.cursorCol = Math.max(Math.max(0, root.todayIndex - root.editableDays + 1),
      Math.min(root.todayIndex, root.cursorCol + dx))
    root.cursorRow = Math.max(0, Math.min(root.habits.length - 1, root.cursorRow + dy))
    root.hoverHabit = root.habits[root.cursorRow]
    root.hoverKey = root.days[root.cursorCol]
  }

  // Enter/Space only toggles once the cursor has been moved with the keys,
  // so a stray Enter while the panel happens to hold focus changes nothing.
  function activateCursor() {
    if (root.habits.length === 0 || !root.keyboardUsed) return
    root.toggleDay(root.habits[root.cursorRow], root.days[root.cursorCol])
  }

  function open() {
    root.cursorRow = 0
    root.cursorCol = root.todayIndex
    root.keyboardUsed = false
    root.hoverHabit = ""
    root.hoverKey = ""
    if (hostWidget) hostWidget.refresh()
    root.controller.show()
    Qt.callLater(function() {
      if (root.opened) setCenterHoverRevealSuppressed(true)
    })
  }

  function close() {
    setCenterHoverRevealSuppressed(false)
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  // root.bar is the plugin-facing bar API, whose flag is read-only; it
  // exposes a setter instead.
  function setCenterHoverRevealSuppressed(value) {
    if (root.bar && typeof root.bar.setCenterHoverRevealSuppressed === "function")
      root.bar.setCenterHoverRevealSuppressed(value)
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: true
    focusTarget: keyCatcher
    // contentWidth is the card's full width, so add the side padding and
    // border that the card draws inside it.
    contentWidth: panel.fittedContentWidth(content.implicitWidth + panel.padding * 2
      + Border.left(panel.borderSpec) + Border.right(panel.borderSpec))
    contentHeight: panel.fittedContentHeight(content.implicitHeight, Style.space(520))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) { root.moveCursor(dx, dy) }
      onActivateRequested: root.activateCursor()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: content
        width: parent.width
        spacing: Style.space(12)

        // ---- Header.
        Item {
          width: Math.max(header.implicitWidth + headerButtons.width + Style.space(12), grid.implicitWidth)
          implicitWidth: width
          height: Math.max(header.implicitHeight, headerButtons.height)

          Column {
            id: header
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Text {
              text: "Habits"
              color: root.fg
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }

            Text {
              text: (root.fromStart
                  ? "Day " + (root.todayIndex + 1) + " of " + Model.HISTORY_DAYS + " · "
                  : "Last " + Model.HISTORY_DAYS + " days · ")
                + Qt.formatDate(Model.parseKey(root.days[0]), "d MMM") + " – "
                + Qt.formatDate(Model.parseKey(root.days[root.days.length - 1]), "d MMM yyyy")
              color: Qt.darker(root.fg, 1.5)
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          Row {
            id: headerButtons
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            PanelActionButton {
              iconText: "󰈙"
              tooltipText: "Open Habits.md"
              foreground: root.fg
              fontFamily: root.fontFamily
              onClicked: {
                if (root.hostWidget) root.hostWidget.openHistoryFile()
                root.close()
              }
            }

            PanelActionButton {
              iconText: "󰅖"
              tooltipText: "Close"
              foreground: root.fg
              fontFamily: root.fontFamily
              onClicked: root.close()
            }
          }
        }

        Rectangle {
          width: parent.width
          height: Style.spacing.hairline
          color: root.fg
          opacity: 0.12
        }

        // ---- Errors / empty state.
        Text {
          visible: !!root.hostWidget && root.hostWidget.errorText !== ""
          width: grid.implicitWidth
          wrapMode: Text.WordWrap
          text: root.hostWidget ? root.hostWidget.errorText : ""
          color: Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        Text {
          visible: !!root.hostWidget && root.hostWidget.ready && root.habits.length === 0
          width: grid.implicitWidth
          wrapMode: Text.WordWrap
          text: "No habits yet. Add them as a list under \"## Habits\" in Habits.md, e.g.\n- Meditate\n- Fitness"
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }

        // ---- One row per habit.
        Column {
          id: grid
          spacing: Style.space(8)

          Repeater {
            model: root.habits

            Row {
              id: habitRow
              required property string modelData
              required property int index

              spacing: Style.space(10)

              Text {
                width: root.nameWidth
                height: root.cell
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: habitRow.modelData
                color: root.fg
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }

              Row {
                spacing: root.gap

                Repeater {
                  model: root.days

                  Rectangle {
                    id: dayCell
                    required property string modelData
                    required property int index

                    readonly property bool done: root.isDone(habitRow.modelData, modelData)
                    readonly property bool isToday: index === root.todayIndex
                    readonly property bool future: index > root.todayIndex
                    readonly property bool editable: !future && index > root.todayIndex - root.editableDays
                    readonly property bool hasCursor: root.keyboardUsed
                      && root.cursorRow === habitRow.index && root.cursorCol === index

                    width: root.cell
                    height: root.cell
                    radius: Style.space(2)
                    color: done ? Color.accent : (editable && cellMouse.containsMouse ? Qt.alpha(root.fg, 0.12) : "transparent")
                    border.width: hasCursor ? Style.space(2) : (done ? 0 : Math.max(1, Style.spacing.hairline))
                    border.color: hasCursor ? root.fg : Qt.alpha(root.fg, editable ? 0.8 : (future ? 0.12 : 0.3))

                    Behavior on color { ColorAnimation { duration: 120 } }

                    MouseArea {
                      id: cellMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: dayCell.editable ? Qt.PointingHandCursor : Qt.ArrowCursor
                      onEntered: {
                        root.hoverHabit = habitRow.modelData
                        root.hoverKey = dayCell.modelData
                      }
                      onClicked: {
                        if (!dayCell.editable) return
                        root.cursorRow = habitRow.index
                        root.cursorCol = dayCell.index
                        root.toggleDay(habitRow.modelData, dayCell.modelData)
                      }
                    }
                  }
                }
              }

              Text {
                width: Style.space(40)
                height: root.cell
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignRight
                text: (root.hostWidget ? root.hostWidget.countRecent(habitRow.modelData) : 0) + "/" + Model.HISTORY_DAYS
                color: root.fg
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Text {
                readonly property int days: root.hostWidget ? root.hostWidget.streak(habitRow.modelData) : 0
                width: Style.space(44)
                height: root.cell
                verticalAlignment: Text.AlignVCenter
                text: "󰈸 " + days
                color: days > 0 ? Color.accent : Qt.darker(root.fg, 1.8)
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: days > 0
              }
            }
          }
        }

        // ---- Footer: what's under the pointer/cursor, or a hint.
        Text {
          visible: root.habits.length > 0
          width: grid.implicitWidth
          elide: Text.ElideRight
          text: root.hoverHabit !== ""
            ? root.describe(root.hoverHabit, root.hoverKey)
            : "Click today or yesterday to check it off · older days are read-only"
          color: Qt.darker(root.fg, 1.5)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}
