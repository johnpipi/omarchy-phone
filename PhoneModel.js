.pragma library

// Pure helpers for the phone widget: everything that reads data coming from
// the `phone` CLI or its favorites file goes through here first, so the QML
// only ever sees bounded, typed values.

var MAX_DIGITS = 32
var MAX_NAME = 64
var MAX_NUMBER = 40
var MAX_PATH = 160
var MAX_PHONES = 8
var MAX_CALLS = 8
var MAX_FAVORITES = 20
var MAX_FAVORITES_KEPT = 500
var MAX_LINE = 65536
var MAX_ERROR = 160

var CALL_STATES = ["active", "held", "dialing", "alerting", "incoming", "waiting"]

// The only strings ever handed to `phone dial` or `phone tones`.
// At least one digit, * or #, and + only as the first character: a lone
// "+" would be read by the CLI as a contact name to look up.
var DIALABLE = /^\+?[0-9*#]{1,31}$/
// Keypad tones: digits, * and #.
var TONES = /^[0-9*#]{1,32}$/

// C0 and C1 controls (newlines included) become spaces; bidi overrides,
// isolates and marks are dropped so a name can't reorder what follows it.
// Truncation counts code points, so a surrogate pair is never split.
function capString(value, max) {
  if (typeof value !== "string") return ""
  var clean = value
    .replace(/[\u0000-\u001f\u007f-\u009f]/g, " ")
    .replace(/[\u202a-\u202e\u2066-\u2069\u200e\u200f\u061c]/g, "")
  return truncateCodePoints(clean, max)
}

function truncateCodePoints(text, max) {
  var s = String(text || "")
  if (s.length <= max) return s
  var out = ""
  var count = 0
  for (var i = 0; i < s.length && count < max; i++) {
    var c = s.charCodeAt(i)
    if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
      var d = s.charCodeAt(i + 1)
      if (d >= 0xdc00 && d <= 0xdfff) { out += s[i] + s[i + 1]; i++; count++; continue }
    }
    out += s[i]
    count++
  }
  return out
}

function codePointLength(text) {
  var s = String(text || "")
  var n = 0
  for (var i = 0; i < s.length; i++) {
    var c = s.charCodeAt(i)
    if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
      var d = s.charCodeAt(i + 1)
      if (d >= 0xdc00 && d <= 0xdfff) i++
    }
    n++
  }
  return n
}

// Drop the formatting people write numbers with ("+1 (801) 555-0100"), then
// require the strict dialable form. Returns "" for anything else.
function dialable(value) {
  if (typeof value !== "string") return ""
  var stripped = value.replace(/[ \t\-().]/g, "")
  return DIALABLE.test(stripped) ? stripped : ""
}

function isDialable(value) {
  return typeof value === "string" && DIALABLE.test(value)
}

function isTones(value) {
  return typeof value === "string" && TONES.test(value)
}

// Whether two dialable numbers are the same favorite, the way the CLI
// matches callers: equal, or plain numbers (digits, optional leading +)
// both at least 10 digits long with the same last 10 digits (8015550100
// and +18015550100). A number with * or # ("#31#8015550100", caller ID
// hidden) does something different, so it only matches itself.
function sameNumber(a, b) {
  if (!a || !b) return false
  if (a === b) return true
  var plain = /^\+?[0-9]{10,}$/
  if (!plain.test(a) || !plain.test(b)) return false
  var da = a.replace("+", ""), db = b.replace("+", "")
  return da.slice(-10) === db.slice(-10)
}

// Fills %1, %2, ... in one pass, so text put in for one placeholder (a
// name containing "%2") is never itself substituted.
function fill(template) {
  var values = Array.prototype.slice.call(arguments, 1)
  return String(template || "").replace(/%([1-9])/g, function(m, n) {
    var i = Number(n) - 1
    return i < values.length ? String(values[i]) : m
  })
}

function normalizeCall(raw) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null
  if (CALL_STATES.indexOf(raw.state) === -1) return null
  return {
    path: capString(raw.path, MAX_PATH),
    phone: capString(raw.phone, MAX_PATH),
    state: raw.state,
    number: capString(raw.number, MAX_NUMBER),
    name: capString(raw.name, MAX_NAME)
  }
}

function normalizePhone(raw) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null
  return {
    path: capString(raw.path, MAX_PATH),
    address: capString(raw.address, 32),
    transportState: capString(raw.transport_state, 32)
  }
}

// One line of `phone watch --json` / `phone status --json`, or null when the
// line is not a status object (the caller ignores it).
function parseStatus(line) {
  var text = String(line || "")
  if (text.length === 0 || text.length > MAX_LINE) return null
  var raw
  try { raw = JSON.parse(text) } catch (e) { return null }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null
  if (typeof raw.service !== "boolean") return null
  var phones = []
  if (Array.isArray(raw.phones)) {
    for (var i = 0; i < raw.phones.length && phones.length < MAX_PHONES; i++) {
      var p = normalizePhone(raw.phones[i])
      if (p) phones.push(p)
    }
  }
  var calls = []
  if (Array.isArray(raw.calls)) {
    for (var j = 0; j < raw.calls.length && calls.length < MAX_CALLS; j++) {
      var c = normalizeCall(raw.calls[j])
      if (c) calls.push(c)
    }
  }
  return { service: raw.service, phones: phones, calls: calls }
}

// `phone favorites --json`. Each entry keeps its name and the number as
// written (for display) plus the dialable form, "" when it is not one.
function parseFavorites(text) {
  var raw
  try { raw = JSON.parse(String(text || "").slice(0, MAX_LINE)) } catch (e) { return [] }
  if (!Array.isArray(raw)) return []
  var out = []
  // All of them (up to 500), not just the rows shown: the Replace check
  // and the remove rule need every name.
  for (var i = 0; i < raw.length && out.length < MAX_FAVORITES_KEPT; i++) {
    var item = raw[i]
    if (!item || typeof item !== "object" || Array.isArray(item)) continue
    var shown = capString(item.number, MAX_NUMBER)
    var name = capString(item.name, MAX_NAME)
    if (!name && !shown) continue
    out.push({
      name: name,
      removeName: typeof item.name === "string" ? item.name : "",
      number: shown,
      dial: dialable(typeof item.number === "string" ? item.number : "")
    })
  }
  // Removing goes by name, and the CLI cleans the name and matches it
  // ignoring case: offer it only for a name that comes back from cleaning
  // unchanged and that no other favorite shares, ignoring case (the CLI
  // would remove both).
  var keyCount = ({})
  var keys = []
  for (var j = 0; j < out.length; j++) {
    var key = favoriteKey(out[j].removeName || out[j].name)
    keys.push(key)
    keyCount[key] = (keyCount[key] || 0) + 1
  }
  for (var k = 0; k < out.length; k++) {
    var rawName = out[k].removeName
    var ok = rawName !== "" && rawName === favoriteName(rawName) && keyCount[keys[k]] === 1
    out[k].key = keys[k]
    if (!ok) out[k].removeName = ""
  }
  return out
}

function firstCallIn(calls, states) {
  for (var s = 0; s < states.length; s++)
    for (var i = 0; i < calls.length; i++)
      if (calls[i].state === states[s]) return calls[i]
  return null
}

function firstErrorLine(text) {
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim()
    if (line) return capString(line, MAX_ERROR)
  }
  return ""
}

function ellipsize(text, max) {
  var s = String(text || "")
  return codePointLength(s) > max ? truncateCodePoints(s, Math.max(1, max - 1)) + "\u2026" : s
}

// A name for `phone favorites add`/`remove`, cleaned the way the CLI's
// clean_favorite_name does: every character Python calls non-printable
// (controls, format characters such as zero-width space and soft hyphen,
// separators such as NBSP, private use, unassigned) becomes a space, runs
// of whitespace collapse to one space, the ends are trimmed, and it is cut
// to 64 code points. "" when nothing usable is left (empty, or starting
// with "#", which the CLI refuses).
var MAX_FAVORITE_NAME = 64
var UNICODE_CLASSES = false
var NON_PRINTABLE = (function() {
  try {
    var re = new RegExp("[\\p{Cc}\\p{Cf}\\p{Cs}\\p{Co}\\p{Cn}\\p{Zl}\\p{Zp}\\u00a0\\u1680\\u2000-\\u200a\\u202f\\u205f\\u3000]", "gu")
    UNICODE_CLASSES = "a\u200bb".replace(re, " ") === "a b"
    if (UNICODE_CLASSES) return re
  } catch (e) {}
  {
    // Without Unicode property escapes: the common ones by hand.
    return /[\u0000-\u001f\u007f-\u00a0\u00ad\u0600-\u0605\u061c\u06dd\u070f\u1680\u180e\u2000-\u200f\u2028-\u202f\u205f-\u2064\u2066-\u206f\u3000\ue000-\uf8ff\ufeff\ufff9-\ufffb]/g
  }
})()

// Code points past what the regex covers that Python also calls
// non-printable: supplementary private use (Nerd Font glyphs live there),
// tag characters, the musical format controls, and noncharacters.
function nonPrintableCodePoint(c) {
  return (c >= 0xf0000 && c <= 0x10fffd) || (c >= 0x100000)
    || (c >= 0xe0000 && c <= 0xe007f)
    || (c >= 0x1d173 && c <= 0x1d17a)
    || (c >= 0xfdd0 && c <= 0xfdef)
    || (c >= 0xfff0 && c <= 0xfff8)
    || (c & 0xfffe) === 0xfffe
}

function spaceOutCodePoints(text) {
  var out = ""
  for (var i = 0; i < text.length; i++) {
    var c = text.charCodeAt(i)
    var unit = text[i]
    if (c >= 0xd800 && c <= 0xdbff && i + 1 < text.length) {
      var d = text.charCodeAt(i + 1)
      if (d >= 0xdc00 && d <= 0xdfff) {
        c = 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00)
        unit = text[i] + text[i + 1]
        i++
      }
    }
    // A surrogate still standing here has no partner.
    out += (c >= 0xd800 && c <= 0xdfff) || nonPrintableCodePoint(c) ? " " : unit
  }
  return out
}

function favoriteName(value) {
  if (typeof value !== "string") return ""
  var s = spaceOutCodePoints(value.slice(0, MAX_LINE).replace(NON_PRINTABLE, " ")).split(/\s+/).join(" ").trim()
  s = truncateCodePoints(s, MAX_FAVORITE_NAME).trim()
  return s.charAt(0) === "#" ? "" : s
}

// How the CLI compares names.
function favoriteKey(name) {
  return favoriteName(String(name || "")).toLowerCase()
}

function sameArgs(a, b) {
  if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false
  for (var i = 0; i < a.length; i++) if (a[i] !== b[i]) return false
  return true
}

// One or more /segment parts: no "//", no trailing "/".
var CALL_PATH_SHAPE = /^(\/[A-Za-z0-9_]+)+$/
function validCallPath(path) {
  return typeof path === "string" && path.length <= 129 && CALL_PATH_SHAPE.test(path)
}
var EXPECT_NUMBER = /^--expect-number=\+?[0-9*#]{1,31}$/

function findCall(calls, path) {
  if (!Array.isArray(calls)) return null
  for (var i = 0; i < calls.length; i++) if (calls[i].path === path) return calls[i]
  return null
}

// The --expect-number argument for a call, always in =value form so it can
// never be read as an option, or null (leave it out) when the call has no
// number yet or it isn't in a form to compare.
function expectNumberArg(call) {
  var n = call ? dialable(call.number) : ""
  return n ? "--expect-number=" + n : null
}

// The number in an --expect-number argument, or "" when there is none.
function expectedNumber(arg) {
  return typeof arg === "string" && arg.indexOf("--expect-number=") === 0 ? arg.slice(16) : ""
}

// A call is "a different call" only when it had a number and now has a
// different one; a number turning up for a call that had none is the same
// call gaining its caller ID.
function numberChanged(expected, call) {
  if (!expected || !call) return false
  var now = dialable(call.number)
  return now !== "" && now !== expected
}

// The only argument shapes ever handed to the CLI. Call actions must name
// a call that is in `calls` (the current status).
function validAction(args, calls) {
  if (!Array.isArray(args) || args.length === 0) return false
  for (var i = 0; i < args.length; i++) if (typeof args[i] !== "string") return false
  var verb = args[0]
  if (verb === "answer" || verb === "decline") {
    if (args.length !== 3 && args.length !== 4) return false
    if (args[1] !== "--call" || !validCallPath(args[2]) || !findCall(calls, args[2])) return false
    return args.length === 3 || EXPECT_NUMBER.test(args[3])
  }
  if (verb === "hangup") {
    if (args.length !== 3 && args.length !== 4) return false
    if (args[1] !== "--call" || !validCallPath(args[2]) || !findCall(calls, args[2])) return false
    return args.length === 3 || EXPECT_NUMBER.test(args[3])
  }
  if (verb === "dial") return args.length === 2 && isDialable(args[1])
  if (verb === "tones") return args.length === 2 && isTones(args[1])
  if (verb === "favorites") {
    if (args.length === 5 && args[1] === "add" && args[2] === "--")
      return args[3] !== "" && args[3] === favoriteName(args[3]) && isDialable(args[4])
    if (args.length === 4 && args[1] === "remove" && args[2] === "--")
      return args[3] !== "" && args[3] === favoriteName(args[3])
    return false
  }
  return false
}

// How a number is shown, for display only: what is stored, compared and
// handed to the CLI stays the raw number. US shapes are grouped
// ((801) 555-0199, +1 (801) 555-0199, 1 (801) 555-0199, 555-0199); anything else (other
// international numbers, which can't be grouped right without per-country
// tables, short codes, numbers with * or #) is shown as it came.
function formatNumber(raw) {
  var text = typeof raw === "string" ? raw : ""
  if (text === "") return ""
  var n = text.replace(/[ \t\-().]/g, "")
  if (!/^\+?[0-9]+$/.test(n)) return text
  var plus = n.charAt(0) === "+"
  var d = plus ? n.slice(1) : n
  function us(ten) { return "(" + ten.slice(0, 3) + ") " + ten.slice(3, 6) + "-" + ten.slice(6) }
  if (!plus && d.length === 10) return us(d)
  // A leading 1 keeps whatever it had: "+1 (…" only when it came with a +.
  if (d.length === 11 && d.charAt(0) === "1") return (plus ? "+1 " : "1 ") + us(d.slice(1))
  if (!plus && d.length === 7) return d.slice(0, 3) + "-" + d.slice(3)
  return text
}
