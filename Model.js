// Pure JavaScript helpers shared by Panel.qml and Node unit tests.
var MAX_DEVICES = 32
var MAX_ID_LENGTH = 128

function hasControlChars(text) {
  for (var i = 0; i < text.length; i++) {
    var code = text.charCodeAt(i)
    if (code < 32 || code === 127) return true
  }
  return false
}

function cleanId(value) {
  if (typeof value !== "string") return ""
  var trimmed = value.trim()
  if (!trimmed || trimmed.length > MAX_ID_LENGTH) return ""
  if (trimmed.charAt(0) === "-") return ""
  if (hasControlChars(trimmed)) return ""
  return trimmed
}

function cleanText(value, maxLength) {
  if (typeof value !== "string") return ""
  var limit = maxLength || 96
  var cleaned = value.replace(/[\r\n\t]+/g, " ").trim()
  if (!cleaned) return ""
  if (cleaned.length > limit) return cleaned.slice(0, limit - 1) + "..."
  return cleaned
}

function sanitizeFileSegment(value) {
  var raw = String(value || "phone").replace(/[^A-Za-z0-9._-]+/g, "-")
  raw = raw.replace(/^-+|-+$/g, "")
  if (!raw) return "phone"
  return raw.slice(0, 40)
}

function normalizeMode(value) {
  return String(value || "").toLowerCase() === "cloud" ? "cloud" : "local"
}

function clampIndex(index, length) {
  if (!length || length <= 0) return 0
  if (index < 0) return 0
  if (index >= length) return length - 1
  return index
}

function moveIndex(index, delta, length) {
  if (!length || length <= 0) return 0
  return clampIndex(index + delta, length)
}

function buildDevicesArgv(mode) {
  return normalizeMode(mode) === "cloud"
    ? ["phone", "--cloud", "devices", "--json"]
    : ["phone", "devices", "--json"]
}

function buildDoctorArgv(mode) {
  return normalizeMode(mode) === "cloud"
    ? ["phone", "--cloud", "doctor", "--json"]
    : ["phone", "doctor", "--json"]
}

function platformIcon(platform) {
  var p = String(platform || "").toLowerCase()
  if (p === "ios" || p === "iphone" || p === "macos") return "󰀵"
  if (p === "android") return "󰀲"
  return "󰄜"
}

function deviceMetaLine(device) {
  if (!device) return ""
  var parts = []
  if (device.osTag) parts.push(device.osTag)
  if (device.transport) parts.push(device.transport)
  if (device.driver) parts.push(device.driver)
  return parts.join(" · ")
}

function deviceStateLabel(device) {
  if (!device) return "unknown"
  var state = String(device.state || "").toLowerCase()
  if (device.ready || state === "ready" || state === "device") return "ready"
  if (state === "no permissions") return "no permissions"
  if (state === "unauthorized") return "unauthorized"
  if (state === "offline") return "offline"
  if (state === "paused") return "paused"
  return cleanText(state, 24) || "unavailable"
}

function parseDevicesJson(raw, mode) {
  var activeMode = normalizeMode(mode)
  var text = String(raw || "").trim()
  if (!text) return { ok: false, error: "Empty response from phone-cli", devices: [] }
  var parsed
  try {
    parsed = JSON.parse(text)
  } catch (e) {
    return { ok: false, error: "Invalid JSON from phone-cli", devices: [] }
  }
  if (parsed && parsed.ok === false) {
    return {
      ok: false,
      error: cleanText(String(parsed.error || parsed.message || "phone-cli returned an error"), 120),
      devices: []
    }
  }
  var items = Array.isArray(parsed)
    ? parsed
    : (parsed && Array.isArray(parsed.devices) ? parsed.devices : null)
  if (!items) {
    return { ok: false, error: "Unexpected devices payload from phone-cli", devices: [] }
  }

  var list = []
  var seen = {}
  for (var i = 0; i < items.length && list.length < MAX_DEVICES; i++) {
    var item = items[i]
    if (!item || typeof item !== "object") continue
    var id = cleanId(String(item.id || ""))
    if (!id || seen[id]) continue
    seen[id] = true
    var platform = cleanText(String(item.platform || "android").toLowerCase(), 24) || "android"
    var osTag = cleanText(String(item.deviceOs || platform).toLowerCase(), 24) || platform
    var driver = cleanText(String(item.driver || (activeMode === "cloud" ? "cloud" : "local")).toLowerCase(), 24)
    var transport = cleanText(String(item.transport || (activeMode === "cloud" ? "cloud" : "")).toLowerCase(), 24)
    var state = cleanText(String(item.state || ""), 32) || (item.ready ? "ready" : "unavailable")
    var ready = Boolean(item.ready || state === "ready" || state === "device")
    var label = cleanText(item.alias || item.name || item.model || id, 48)
    list.push({
      id: id,
      label: label,
      platform: platform,
      osTag: osTag,
      transport: transport,
      driver: driver,
      state: state,
      ready: ready,
      mode: activeMode,
      recoveryHint: ready ? "" : cleanText(String(item.recoveryHint || ""), 120),
      canAct: ready && platform !== "macos"
    })
  }
  return { ok: true, error: "", devices: list }
}

function parseDoctorJson(raw) {
  var text = String(raw || "").trim()
  if (!text) return { ok: false, version: "", iosReady: false, androidReady: false, cloudReady: false, summary: "" }
  var parsed
  try {
    parsed = JSON.parse(text)
  } catch (e) {
    return { ok: false, version: "", iosReady: false, androidReady: false, cloudReady: false, summary: "" }
  }
  if (!parsed || typeof parsed !== "object") {
    return { ok: false, version: "", iosReady: false, androidReady: false, cloudReady: false, summary: "" }
  }
  var ready = parsed.ready && typeof parsed.ready === "object" ? parsed.ready : {}
  return {
    ok: true,
    version: cleanText(String(parsed.version || ""), 24),
    iosReady: Boolean(ready.ios),
    androidReady: Boolean(ready.android),
    cloudReady: Boolean(ready.cloud),
    summary: cleanText(String(parsed.summary || ""), 140)
  }
}

function parseSnapshotSummary(raw) {
  var text = String(raw || "").trim()
  if (!text) return { ok: false, refCount: 0, seq: -1, summary: "Empty snapshot output" }
  var parsed
  try {
    parsed = JSON.parse(text)
  } catch (e) {
    return { ok: false, refCount: 0, seq: -1, summary: "Snapshot returned non-JSON output" }
  }
  if (parsed && parsed.ok === false) {
    return {
      ok: false,
      refCount: 0,
      seq: -1,
      summary: cleanText(String(parsed.error || "Snapshot failed"), 120)
    }
  }
  var screen = parsed && parsed.screen && typeof parsed.screen === "object" ? parsed.screen : parsed
  var elements = screen && Array.isArray(screen.elements) ? screen.elements : []
  var seq = typeof screen.seq === "number" ? screen.seq : -1
  var meta = []
  meta.push(String(elements.length) + " refs")
  if (seq >= 0) meta.push("seq " + String(seq))
  return {
    ok: true,
    refCount: elements.length,
    seq: seq,
    summary: "snapshot saved (" + meta.join(" · ") + ")"
  }
}

function countReady(devices) {
  var list = Array.isArray(devices) ? devices : []
  var n = 0
  for (var i = 0; i < list.length; i++) {
    if (list[i] && list[i].ready) n++
  }
  return n
}

function barLabel(readyCount, showCount, vertical) {
  var glyph = "󰆍"
  if (vertical || !showCount || readyCount <= 0) return glyph
  return glyph + " " + String(readyCount)
}

function barTooltip(mode, readyCount, totalCount, cliMissing) {
  if (cliMissing) return "phone-cli: add phone binary to PATH"
  var prefix = normalizeMode(mode) === "cloud" ? "phone-cli (--cloud)" : "phone-cli"
  if (totalCount === 0) return prefix + ": 0 devices"
  return prefix + ": " + String(readyCount) + " ready of " + String(totalCount)
}

function buildActionArgv(device, action, mode, screenshotPath) {
  if (!device || !action || !device.canAct) return null
  var id = cleanId(device.id)
  if (!id) return null
  var prefix = normalizeMode(mode) === "cloud"
    ? ["phone", "--cloud", "--device", id]
    : ["phone", "--device", id]

  if (action === "live") {
    return prefix.concat(["live", "--open"])
  }
  if (action === "snapshot") {
    return prefix.concat(["snapshot", "-i", "--json"])
  }
  if (action === "screenshot") {
    var outPath = typeof screenshotPath === "string" ? screenshotPath.trim() : ""
    if (!outPath || outPath.charAt(0) === "-" || hasControlChars(outPath)) return null
    return prefix.concat(["screenshot", outPath])
  }
  if (action === "home" || action === "back") {
    return prefix.concat(["press", action])
  }
  return null
}

if (typeof module !== "undefined") {
  module.exports = {
    MAX_DEVICES: MAX_DEVICES,
    cleanId: cleanId,
    cleanText: cleanText,
    sanitizeFileSegment: sanitizeFileSegment,
    normalizeMode: normalizeMode,
    clampIndex: clampIndex,
    moveIndex: moveIndex,
    buildDevicesArgv: buildDevicesArgv,
    buildDoctorArgv: buildDoctorArgv,
    platformIcon: platformIcon,
    deviceMetaLine: deviceMetaLine,
    deviceStateLabel: deviceStateLabel,
    parseDevicesJson: parseDevicesJson,
    parseDoctorJson: parseDoctorJson,
    parseSnapshotSummary: parseSnapshotSummary,
    countReady: countReady,
    barLabel: barLabel,
    barTooltip: barTooltip,
    buildActionArgv: buildActionArgv
  }
}
