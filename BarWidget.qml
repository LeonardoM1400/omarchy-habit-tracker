import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Bar strip of today's habit squares, and the owner of the habit data.
//
// The markdown history file is the only state: it's read on load, watched
// for hand edits, and rewritten (atomically) on every toggle. The squares
// are display-only: any click opens the 30-day panel (Panel.qml), which is
// where habits get checked off, and which reads everything from this widget.
BarWidget {
  id: root
  moduleName: Model.PLUGIN_ID

  // ---- History file. Override per-widget in shell.json with
  //      { "id": "local.habit-tracker", "file": "~/somewhere/Habits.md" }.
  readonly property string defaultPath: "~/Documents/Habits.md"
  readonly property string historyPath: {
    var p = String(root.setting("file", root.defaultPath))
    return p.indexOf("~/") === 0 ? Quickshell.env("HOME") + p.slice(1) : p
  }
  readonly property string historyDir: root.historyPath.slice(0, root.historyPath.lastIndexOf("/"))

  property date today: new Date()
  readonly property string todayKey: Model.dateKey(root.today)

  // Optional tracking start date ("YYYY-MM-DD"), e.g. in shell.json:
  // { "id": "local.habit-tracker", "startDate": "2026-12-01" }.
  // The panel never shows days before it.
  readonly property string startKey: {
    var s = String(root.setting("startDate", "") || "").trim()
    return Model.parseKey(s) ? s : ""
  }

  // Parsed file. Replaced wholesale on every load/write so bindings that
  // read it (isDone, streak, ...) re-evaluate.
  property var model: Model.emptyModel()
  readonly property var habits: root.model.habits
  // True once the file has been read (or created) successfully. Writes are
  // refused until then, so a read error can never clobber your history.
  property bool ready: false
  property string errorText: ""

  function isDone(habit, key) { return Model.isDone(root.model, key, habit) }
  function streak(habit) { return Model.streak(root.model, habit, root.today) }
  // Days before startDate don't count.
  function countRecent(habit) {
    var keys = Model.windowDays(root.today, Model.HISTORY_DAYS, root.startKey)
    var n = 0
    for (var i = 0; i < keys.length && keys[i] <= root.todayKey; i++)
      if (Model.isDone(root.model, keys[i], habit)) n++
    return n
  }

  function toggleHabit(habit, key) {
    if (!root.ready) return
    var day = key || root.todayKey
    var next = Model.toggle(historyFile.text(), day, habit, root.today)
    root.model = Model.parse(next)
    console.info(Model.PLUGIN_ID + ": " + habit + " on " + day + " -> "
      + (root.isDone(habit, day) ? "done" : "not done") + " (writing " + root.historyPath + ")")
    historyFile.setText(next)
  }

  // Open in Obsidian via its URI scheme (xdg-open sniffs .md as text/plain,
  // which has no handler here, so it silently did nothing).
  function openHistoryFile() {
    Util.execArgv(["obsidian", "obsidian://open?path=" + encodeURIComponent(root.historyPath)])
  }

  function applyText(text) {
    root.model = Model.parse(text)
    root.errorText = ""
    root.ready = true
  }

  function refresh() {
    root.today = new Date()
    historyFile.reload()
  }

  // ---- Panel plumbing (same contract as every bar-widget + panel plugin:
  //      Bar.findPanelWidget needs open/close/opened on this root, and the
  //      popout coordinator needs closeForPopoutSwitch).
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false

  function open() { if (panelLoader.item) panelLoader.item.open() }
  function close() { if (panelLoader.item) panelLoader.item.close() }
  function togglePanel() { if (panelLoader.item) panelLoader.item.toggle() }
  function closeForPopoutSwitch() { if (panelLoader.item) panelLoader.item.closeForPopoutSwitch() }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = squares
    if ("hostWidget" in target) target.hostWidget = root
  }

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  IpcHandler {
    target: Model.PLUGIN_ID

    function refresh(): void { root.broadcast("refresh") }
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
  }

  // ---- Data.
  FileView {
    id: historyFile
    path: root.historyPath
    watchChanges: true
    atomicWrites: true
    printErrors: false

    onLoaded: root.applyText(text())
    onFileChanged: reload()
    onLoadFailed: function(error) {
      if (error === FileViewError.FileNotFound) {
        createDirProc.running = true
      } else {
        root.ready = false
        root.errorText = "Can't read " + root.historyPath + " (" + FileViewError.toString(error) + ")"
      }
    }
    onSaveFailed: function(error) {
      root.errorText = "Couldn't save " + root.historyPath + " (" + FileViewError.toString(error) + ")"
      reload()
    }
  }

  // First run: create the folder, then a starter file with the default habits.
  Process {
    id: createDirProc
    command: ["mkdir", "-p", root.historyDir]
    running: false
    onExited: function(code) {
      if (code !== 0) {
        root.errorText = "Couldn't create " + root.historyDir
        return
      }
      console.info(Model.PLUGIN_ID + ": " + root.historyPath + " not found, creating it")
      var text = Model.newFileText(new Date())
      root.applyText(text)
      historyFile.setText(text)
    }
  }

  // Midnight rollover, plus a slow safety re-read in case an editor's save
  // (write-to-temp + rename) slipped past the file watcher.
  Timer {
    interval: 30000
    running: true
    repeat: true
    onTriggered: {
      if (Model.dateKey(new Date()) !== root.todayKey) root.today = new Date()
      historyFile.reload()
    }
  }

  // ---- Bar UI.
  readonly property color onColor: Color.accent
  readonly property color offColor: root.bar ? root.bar.barForeground : Color.foreground
  readonly property int squareSize: Style.space(10)

  implicitWidth: root.habits.length > 0 ? squares.implicitWidth : placeholder.implicitWidth
  implicitHeight: root.habits.length > 0 ? squares.implicitHeight : placeholder.implicitHeight

  Grid {
    id: squares
    anchors.fill: parent
    columns: root.vertical ? 1 : Math.max(1, root.habits.length)
    rowSpacing: 0
    columnSpacing: 0

    Repeater {
      model: root.habits

      WidgetButton {
        id: square
        required property string modelData

        readonly property bool done: root.isDone(modelData, root.todayKey)
        readonly property int streakDays: root.streak(modelData)

        bar: root.bar
        hasVisualContent: true
        fixedWidth: root.vertical ? root.barSize : root.squareSize + Style.space(6)
        fixedHeight: root.vertical ? root.squareSize + Style.space(6) : root.barSize
        tooltipText: modelData + (done ? " · done today" : " · not done yet")
          + (streakDays > 0 ? " · " + streakDays + "-day streak" : "")
          + "\nClick to open"

        // Display only: any click opens the panel, where habits are checked off.
        onPressed: function(button) { root.togglePanel() }

        Rectangle {
          anchors.centerIn: parent
          width: root.squareSize
          height: root.squareSize
          radius: Style.space(2)
          color: square.done ? root.onColor : "transparent"
          border.width: square.done ? 0 : Math.max(1, Style.spacing.hairline)
          border.color: Qt.alpha(root.offColor, 0.55)

          Behavior on color { ColorAnimation { duration: 160 } }
        }
      }
    }
  }

  // Shown instead of the squares while loading, on errors, or when the
  // file has no "## Habits" list -- click opens the panel explaining why.
  WidgetButton {
    id: placeholder
    anchors.fill: parent
    visible: root.habits.length === 0
    bar: root.bar
    text: root.errorText !== "" ? "⚠ Habits" : "Habits"
    active: root.errorText !== ""
    tooltipText: root.errorText !== "" ? root.errorText : "No habits yet: add some under \"## Habits\" in " + root.historyPath
    onPressed: function(button) { root.togglePanel() }
  }
}
