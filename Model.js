// Pure date + markdown logic for the Habit Tracker plugin. No Qt/QML
// dependency here, so it can be unit-tested with plain node (see
// test/model.test.js).
//
// The markdown file is the single source of truth. Its shape:
//
//   # Habits                      <- anything above the first month heading
//   ## Habits                        is kept verbatim ("preamble"); the
//   - Meditate                       "## Habits" list inside it defines
//   - Journaling                     which habits exist
//
//   ## 2026-09                    <- one section per month, newest first
//   | Date       | Meditate | Journaling |
//   |------------|----------|------------|
//   | 2026-09-29 | x        |            |
//   | 2026-09-30 | x        | x          |
//
// The plugin only ever rewrites the month sections. Notes you write under
// a month heading (outside the table) are kept below that month's table.

// Keep in sync with manifest.json's "id".
var PLUGIN_ID = "local.habit-tracker"

var DEFAULT_HABITS = ["Meditate", "Journaling", "Fitness", "Stretching"]
var HISTORY_DAYS = 30
var DONE_MARK = "x"

// ---------------------------------------------------------------- dates

function pad2(n) {
  return n < 10 ? "0" + n : String(n)
}

// "YYYY-MM-DD" in local time, so the day rolls over at local midnight.
function dateKey(date) {
  return date.getFullYear() + "-" + pad2(date.getMonth() + 1) + "-" + pad2(date.getDate())
}

function monthKey(date) {
  return date.getFullYear() + "-" + pad2(date.getMonth() + 1)
}

function parseKey(key) {
  var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(key)
  return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : null
}

// Calendar-day arithmetic (DST-safe: never adds raw milliseconds).
function addDays(date, n) {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate() + n)
}

// The last `count` day keys, oldest first, ending with `today`.
function lastDays(today, count) {
  var out = []
  for (var i = count - 1; i >= 0; i--) out.push(dateKey(addDays(today, -i)))
  return out
}

// The `count` day keys shown in the panel, oldest first. Normally the last
// `count` days ending today; with a start date, the window begins on that
// date (so early on it runs into the future) until today passes the end of
// it, then it rolls like usual.
function windowDays(today, count, startKey) {
  var start = addDays(today, -(count - 1))
  var s = startKey ? parseKey(startKey) : null
  if (s && s > start && s <= today) start = s
  var out = []
  for (var i = 0; i < count; i++) out.push(dateKey(addDays(start, i)))
  return out
}

// ---------------------------------------------------------------- names

// Habit names are matched case-insensitively and whitespace-insensitively,
// so "fitness" in a table header still lines up with "- Fitness".
function normName(name) {
  return String(name || "").trim().replace(/\s+/g, " ").toLowerCase()
}

// A pipe would break the markdown table, so it is swapped for a slash.
function cleanName(name) {
  return String(name || "").replace(/\|/g, "/").trim().replace(/\s+/g, " ")
}

function isDoneCell(cell) {
  return /^(x|✓|✔|\[x\]|1|y|yes|done)$/i.test(String(cell || "").trim())
}

// ---------------------------------------------------------------- parse

var MONTH_HEADING = /^##\s+(\d{4}-\d{2})\s*$/
var HABITS_HEADING = /^#{2,3}\s+habits\s*$/i
var ANY_HEADING = /^#{1,6}\s/
var LIST_ITEM = /^\s*[-*+]\s+(?:\[[ xX]\]\s+)?(.+?)\s*$/

// "|---|:--:|" style row between a table's header and its body.
function isSeparatorRow(cells) {
  return cells.length > 0 && cells.every(function(c) { return /^:?-+:?$/.test(c) })
}

function splitRow(line) {
  var s = line.trim()
  if (s.charAt(0) === "|") s = s.slice(1)
  if (s.charAt(s.length - 1) === "|") s = s.slice(0, -1)
  return s.split("|").map(function(c) { return c.trim() })
}

// Accepts "2026-09-30" and Obsidian links like "[[2026-09-30]]".
function rowDate(cell) {
  var m = /^\[{0,2}(\d{4}-\d{2}-\d{2})\]{0,2}$/.exec(String(cell || "").trim())
  return m ? m[1] : ""
}

function emptyModel() {
  return {
    habits: [],        // display names from the "## Habits" list, in order
    marks: {},         // { "YYYY-MM-DD": { normName: true } }
    names: {},         // { normName: display name } for every column seen
    preamble: [],      // lines above the first month heading, verbatim
    monthColumns: {},  // { "YYYY-MM": [display names, header order] }
    monthExtras: {},   // { "YYYY-MM": [non-table lines] }
    trailer: [],       // non-month sections after the months, verbatim
    hasHabitsSection: false
  }
}

function parse(text) {
  var model = emptyModel()
  var lines = String(text || "").replace(/\r\n?/g, "\n").split("\n")
  var zone = "preamble"   // preamble | month | trailer
  var inHabits = false
  var month = ""
  var header = null
  var seenHabit = {}

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    var monthMatch = MONTH_HEADING.exec(line)

    if (monthMatch) {
      zone = "month"
      month = monthMatch[1]
      header = null
      if (!model.monthColumns[month]) model.monthColumns[month] = []
      if (!model.monthExtras[month]) model.monthExtras[month] = []
      continue
    }

    if (zone === "preamble") {
      model.preamble.push(line)
      if (HABITS_HEADING.test(line)) {
        inHabits = true
        model.hasHabitsSection = true
      } else if (ANY_HEADING.test(line)) {
        inHabits = false
      } else if (inHabits) {
        var item = LIST_ITEM.exec(line)
        var name = item ? cleanName(item[1]) : ""
        if (name && !seenHabit[normName(name)]) {
          seenHabit[normName(name)] = true
          model.habits.push(name)
          model.names[normName(name)] = name
        }
      }
      continue
    }

    if (zone === "month" && ANY_HEADING.test(line) && !/^###/.test(line)) {
      zone = "trailer"
    }

    if (zone === "trailer") {
      model.trailer.push(line)
      continue
    }

    // Inside a month section.
    var trimmed = line.trim()
    if (trimmed.charAt(0) === "|") {
      var cells = splitRow(trimmed)
      if (isSeparatorRow(cells)) continue
      var date = rowDate(cells[0])
      if (!date) {
        // A header row: first column is the date label, the rest habits.
        header = cells.slice(1).map(cleanName)
        var cols = model.monthColumns[month]
        for (var h = 0; h < header.length; h++) {
          if (!header[h]) continue
          if (!model.names[normName(header[h])]) model.names[normName(header[h])] = header[h]
          var already = false
          for (var c = 0; c < cols.length; c++) if (normName(cols[c]) === normName(header[h])) already = true
          if (!already) cols.push(header[h])
        }
        continue
      }
      if (header) {
        for (var k = 1; k < cells.length && k - 1 < header.length; k++) {
          if (header[k - 1] && isDoneCell(cells[k])) setMark(model, date, header[k - 1], true)
        }
      }
      continue
    }

    // Any non-table line ends the table; keep it as a note for this month.
    header = null
    if (trimmed !== "") model.monthExtras[month].push(line)
  }

  return model
}

// ---------------------------------------------------------------- marks

function setMark(model, key, habit, done) {
  var n = normName(habit)
  if (!n) return
  if (!model.names[n]) model.names[n] = cleanName(habit)
  if (done) {
    if (!model.marks[key]) model.marks[key] = {}
    model.marks[key][n] = true
  } else if (model.marks[key]) {
    delete model.marks[key][n]
    var any = false
    for (var h in model.marks[key]) { any = true; break }
    if (!any) delete model.marks[key]
  }
}

function isDone(model, key, habit) {
  var day = model && model.marks ? model.marks[key] : null
  return !!(day && day[normName(habit)])
}

// How many of the last `days` days (ending today) the habit was done.
function countRecent(model, habit, today, days) {
  var keys = lastDays(today, days)
  var n = 0
  for (var i = 0; i < keys.length; i++) if (isDone(model, keys[i], habit)) n++
  return n
}

// Consecutive done days ending today. If today isn't done *yet*, the
// streak still counts up to yesterday, so it doesn't read 0 every morning.
function streak(model, habit, today) {
  var day = isDone(model, dateKey(today), habit) ? today : addDays(today, -1)
  var n = 0
  while (isDone(model, dateKey(day), habit)) {
    n++
    day = addDays(day, -1)
  }
  return n
}

// ---------------------------------------------------------------- write

function sortedMarkKeys(model) {
  var keys = []
  for (var k in model.marks) keys.push(k)
  keys.sort()
  return keys
}

function monthOfKey(key) {
  return key.slice(0, 7)
}

function daysInMonth(month) {
  var y = Number(month.slice(0, 4)), m = Number(month.slice(5, 7))
  return new Date(y, m, 0).getDate()
}

function padCell(text, width) {
  var s = String(text)
  while (s.length < width) s += " "
  return s
}

function renderTable(columns, rows) {
  var headers = ["Date"].concat(columns)
  var widths = headers.map(function(h) { return Math.max(h.length, 3) })
  for (var r = 0; r < rows.length; r++) {
    for (var c = 0; c < rows[r].length; c++) widths[c] = Math.max(widths[c], rows[r][c].length)
  }
  function line(cells) {
    return "| " + cells.map(function(cell, i) { return padCell(cell, widths[i]) }).join(" | ") + " |"
  }
  var out = [line(headers)]
  out.push("|" + widths.map(function(w) { return new Array(w + 3).join("-") }).join("|") + "|")
  for (var j = 0; j < rows.length; j++) out.push(line(rows[j]))
  return out
}

function columnsForMonth(model, month, currentMonth) {
  var cols = []
  var seen = {}
  var current = {}
  for (var i = 0; i < model.habits.length; i++) current[normName(model.habits[i])] = model.habits[i]

  var hasMark = {}
  for (var key in model.marks) {
    if (monthOfKey(key) !== month) continue
    for (var n in model.marks[key]) hasMark[n] = true
  }

  function add(name) {
    var n = normName(name)
    if (!n || seen[n]) return
    seen[n] = true
    cols.push(current[n] || model.names[n] || name)
  }

  // 1. Existing header order, minus columns for removed habits that have
  //    no marks this month (nothing worth keeping).
  var existing = model.monthColumns[month] || []
  for (var e = 0; e < existing.length; e++) {
    var en = normName(existing[e])
    if (current[en] || hasMark[en]) add(existing[e])
  }
  // 2. Current habits -- only from the current month on, so adding a new
  //    habit doesn't sprout empty columns in old months.
  if (month >= currentMonth) for (var h = 0; h < model.habits.length; h++) add(model.habits[h])
  // 3. Any other habit with marks this month (e.g. from a second table).
  for (var m in hasMark) add(model.names[m] || m)
  return cols
}

function serialize(model, today) {
  var todayKey = dateKey(today)
  var currentMonth = monthKey(today)
  var keys = sortedMarkKeys(model)
  var firstKey = keys.length > 0 && keys[0] < todayKey ? keys[0] : todayKey
  var lastKey = keys.length > 0 && keys[keys.length - 1] > todayKey ? keys[keys.length - 1] : todayKey

  var months = {}
  months[currentMonth] = true
  for (var i = 0; i < keys.length; i++) months[monthOfKey(keys[i])] = true
  for (var mk in model.monthExtras) if (model.monthExtras[mk].length > 0) months[mk] = true
  var monthList = []
  for (var mm in months) monthList.push(mm)
  monthList.sort().reverse()   // newest month first

  var out = model.preamble.slice()
  while (out.length > 0 && out[out.length - 1].trim() === "") out.pop()

  for (var j = 0; j < monthList.length; j++) {
    var month = monthList[j]
    var columns = columnsForMonth(model, month, currentMonth)

    // One row per day, continuous from the first tracked day to today, so
    // missed days are visible in the table too.
    var start = month + "-01" > firstKey ? month + "-01" : firstKey
    var monthEnd = month + "-" + pad2(daysInMonth(month))
    var end = monthEnd < lastKey ? monthEnd : lastKey
    var rows = []
    for (var d = parseKey(start); d && dateKey(d) <= end; d = addDays(d, 1)) {
      var key = dateKey(d)
      if (monthOfKey(key) !== month) break
      rows.push([key].concat(columns.map(function(col) { return isDone(model, key, col) ? DONE_MARK : "" })))
    }

    if (out.length > 0) out.push("")
    out.push("## " + month)
    out.push("")
    if (columns.length > 0 && rows.length > 0) out = out.concat(renderTable(columns, rows))
    var extras = model.monthExtras[month] || []
    if (extras.length > 0) {
      if (columns.length > 0 && rows.length > 0) out.push("")
      out = out.concat(extras)
    }
  }

  var trailer = model.trailer.slice()
  while (trailer.length > 0 && trailer[0].trim() === "") trailer.shift()
  while (trailer.length > 0 && trailer[trailer.length - 1].trim() === "") trailer.pop()
  if (trailer.length > 0) out = out.concat([""], trailer)

  return out.join("\n") + "\n"
}

// Flip one habit on one day, returning the new file text. Always works
// from the file's current text so hand edits are never overwritten.
function toggle(text, key, habit, today) {
  var model = parse(text)
  setMark(model, key, habit, !isDone(model, key, habit))
  return serialize(model, today)
}

function newFileText(today) {
  var model = parse([
    "# Habits",
    "",
    "Tracked by the Omarchy Habit Tracker plugin (" + PLUGIN_ID + ").",
    "Edit the list below to add or remove habits; mark a day done with an `x`.",
    "",
    "## Habits",
    ""
  ].concat(DEFAULT_HABITS.map(function(h) { return "- " + h })).join("\n"))
  return serialize(model, today)
}

if (typeof module !== "undefined") {
  module.exports = {
    PLUGIN_ID: PLUGIN_ID,
    DEFAULT_HABITS: DEFAULT_HABITS,
    HISTORY_DAYS: HISTORY_DAYS,
    pad2: pad2,
    dateKey: dateKey,
    monthKey: monthKey,
    parseKey: parseKey,
    addDays: addDays,
    lastDays: lastDays,
    windowDays: windowDays,
    normName: normName,
    isDoneCell: isDoneCell,
    emptyModel: emptyModel,
    parse: parse,
    setMark: setMark,
    isDone: isDone,
    countRecent: countRecent,
    streak: streak,
    serialize: serialize,
    toggle: toggle,
    newFileText: newFileText
  }
}
