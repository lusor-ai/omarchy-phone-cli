import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "io.github.lusor-ai.phone-cli"
  ipcTarget: "io.github.lusor-ai.phone-cli"

  property string activeMode: Model.normalizeMode(setting("defaultMode", "local"))
  property var devices: []
  property int readyCount: 0
  property int selectedIndex: 0
  property bool cursorActive: false
  property bool pollActive: false
  property bool refreshing: false
  property bool cliMissing: false
  property string listError: ""
  property string cliVersion: ""
  property bool iosReady: false
  property bool androidReady: false
  property bool cloudReady: false
  property bool doctorLoaded: false
  property string liveDeviceId: ""
  property string statusLine: ""
  property bool statusIsError: false

  readonly property int pollIntervalMs: Math.max(5, Math.min(300, Number(setting("pollSeconds", 15)) || 15)) * 1000
  readonly property bool showCount: setting("showCount", true) !== false
  readonly property bool vertical: Boolean(root.bar && root.bar.vertical)
  readonly property color panelForeground: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property string panelFontFamily: root.bar ? root.bar.fontFamily : Style.font.family

  readonly property string homeDir: Quickshell.env("HOME") || ""
  readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || (root.homeDir + "/.cache")) + "/omarchy"
  readonly property string cachePath: root.cacheDir + "/io.github.lusor-ai.phone-cli.json"
  readonly property string snapshotPath: root.cacheDir + "/phone-cli-snapshot.txt"
  readonly property string picturesDir: Quickshell.env("XDG_PICTURES_DIR") || (root.homeDir + "/Pictures")

  function pokeIdle() {
    pollActive = true
    idleTimer.restart()
  }

  function showStatus(message, isError) {
    statusLine = Model.cleanText(message, 130)
    statusIsError = Boolean(isError)
    if (statusLine) statusTimer.restart()
  }

  function displayPath(fullPath) {
    if (root.homeDir && fullPath.indexOf(root.homeDir) === 0) {
      return "~" + fullPath.slice(root.homeDir.length)
    }
    return fullPath
  }

  function applyCache(text) {
    try {
      var data = JSON.parse(String(text || "{}"))
      if (!data || typeof data !== "object") return
      if (typeof data.activeMode === "string") activeMode = Model.normalizeMode(data.activeMode)
      if (Array.isArray(data.devices)) {
        devices = data.devices.slice(0, Model.MAX_DEVICES)
        readyCount = Model.countReady(devices)
        selectedIndex = Model.clampIndex(selectedIndex, devices.length)
      }
      if (typeof data.cliVersion === "string") cliVersion = data.cliVersion
    } catch (e) {}
  }

  function writeCache() {
    try {
      cacheFile.setText(JSON.stringify({
        activeMode: activeMode,
        devices: devices,
        cliVersion: cliVersion
      }))
    } catch (e) {}
  }

  function setMode(nextMode) {
    var normalized = Model.normalizeMode(nextMode)
    pokeIdle()
    if (activeMode === normalized) return
    activeMode = normalized
    listError = ""
    devices = []
    readyCount = 0
    selectedIndex = 0
    refresh()
  }

  function toggleMode() {
    setMode(activeMode === "cloud" ? "local" : "cloud")
  }

  function userRefresh() {
    pokeIdle()
    refresh()
  }

  function refresh() {
    refreshing = true
    if (!devicesProc.running) {
      devicesProc.requestMode = activeMode
      devicesProc.command = Model.buildDevicesArgv(activeMode)
      devicesProc.running = true
    }
    if (!doctorProc.running) {
      doctorProc.command = Model.buildDoctorArgv(activeMode)
      doctorProc.running = true
    }
  }

  function moveCursor(delta) {
    pokeIdle()
    if (devices.length === 0) return
    cursorActive = true
    selectedIndex = Model.moveIndex(selectedIndex, delta, devices.length)
  }

  function selectedDevice() {
    if (selectedIndex < 0 || selectedIndex >= devices.length) return null
    return devices[selectedIndex] || null
  }

  function toggleLive(device) {
    pokeIdle()
    if (!device) return
    if (liveProc.running && liveDeviceId === device.id) {
      liveDeviceId = ""
      liveProc.running = false
      showStatus("Stopped phone live for " + device.label, false)
      return
    }
    var argv = Model.buildActionArgv(device, "live", activeMode, "")
    if (!argv) {
      showStatus("phone live unavailable for " + device.label, true)
      return
    }
    if (liveProc.running) liveProc.running = false
    liveDeviceId = device.id
    liveProc.targetLabel = device.label
    liveProc.command = argv
    liveProc.running = true
    showStatus("Launched phone live for " + device.label, false)
  }

  function runSnapshot(device) {
    pokeIdle()
    if (!device || snapshotProc.running) return
    var argv = Model.buildActionArgv(device, "snapshot", activeMode, "")
    if (!argv) {
      showStatus("Snapshot unavailable for " + device.label, true)
      return
    }
    snapshotProc.targetLabel = device.label
    snapshotProc.command = argv
    snapshotProc.running = true
  }

  function runAction(device, action) {
    pokeIdle()
    if (!device || actionProc.running) return
    var outPath = ""
    if (action === "screenshot") {
      var stamp = Qt.formatDateTime(new Date(), "yyyyMMdd-hhmmss")
      var safeName = Model.sanitizeFileSegment(device.label || device.id)
      outPath = root.picturesDir + "/phone-cli-" + safeName + "-" + stamp + ".png"
    }
    var argv = Model.buildActionArgv(device, action, activeMode, outPath)
    if (!argv) {
      showStatus("Action unavailable for " + device.label, true)
      return
    }
    actionProc.pendingMessage = action === "screenshot"
      ? "Saved screenshot -> " + displayPath(outPath)
      : "Sent " + action + " to " + device.label
    actionProc.command = argv
    actionProc.running = true
  }

  function stateColorFor(device) {
    if (!device) return Commons.Color.muted
    if (device.ready) return Commons.Color.accent
    if (device.state === "unauthorized" || device.state === "no permissions" || device.state === "paused") {
      return Commons.Color.warning
    }
    return Commons.Color.urgent
  }

  onOpenedChanged: {
    if (opened) {
      cursorActive = false
      userRefresh()
    } else {
      pollActive = false
      idleTimer.stop()
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: devicesProc
    property int runId: 0
    property bool sawExit: false
    property string requestMode: "local"
    property string collected: ""
    property bool stdoutDone: false
    property bool procExited: false
    property int lastExitCode: -1
    onRunningChanged: {
      if (running) {
        runId = runId + 1
        sawExit = false
        collected = ""
        stdoutDone = false
        procExited = false
        lastExitCode = -1
      } else if (!sawExit) {
        var failedRun = runId
        Qt.callLater(function() {
          if (devicesProc.runId !== failedRun || devicesProc.sawExit || devicesProc.running) return
          root.cliMissing = true
          root.listError = "phone binary not found on PATH"
          root.devices = []
          root.readyCount = 0
          root.refreshing = false
        })
      }
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        devicesProc.collected = text
        devicesProc.stdoutDone = true
        devicesProc.maybeFinish()
      }
    }
    onExited: function(exitCode) {
      devicesProc.sawExit = true
      devicesProc.lastExitCode = exitCode
      devicesProc.procExited = true
      devicesProc.maybeFinish()
    }
    function maybeFinish() {
      if (!procExited) return
      if (lastExitCode === 0 && !stdoutDone) return
      if (requestMode !== root.activeMode) {
        collected = ""
        return
      }
      root.cliMissing = false
      var parsed = Model.parseDevicesJson(collected, requestMode)
      collected = ""
      if (parsed.ok) {
        root.devices = parsed.devices
        root.readyCount = Model.countReady(parsed.devices)
        root.selectedIndex = Model.clampIndex(root.selectedIndex, parsed.devices.length)
        root.listError = ""
        root.writeCache()
      } else {
        root.devices = []
        root.readyCount = 0
        root.listError = parsed.error || ("phone devices failed (exit " + String(lastExitCode) + ")")
      }
      root.refreshing = false
    }
  }

  Process {
    id: doctorProc
    property int runId: 0
    property bool sawExit: false
    property string collected: ""
    property bool stdoutDone: false
    property bool procExited: false
    onRunningChanged: {
      if (running) {
        runId = runId + 1
        sawExit = false
        collected = ""
        stdoutDone = false
        procExited = false
      } else if (!sawExit) {
        var failedRun = runId
        Qt.callLater(function() {
          if (doctorProc.runId !== failedRun || doctorProc.sawExit || doctorProc.running) return
          root.doctorLoaded = false
        })
      }
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        doctorProc.collected = text
        doctorProc.stdoutDone = true
        doctorProc.maybeFinish()
      }
    }
    onExited: function() {
      doctorProc.sawExit = true
      doctorProc.procExited = true
      doctorProc.maybeFinish()
    }
    function maybeFinish() {
      if (!procExited || !stdoutDone) return
      var parsed = Model.parseDoctorJson(collected)
      collected = ""
      if (parsed.ok) {
        root.doctorLoaded = true
        if (parsed.version) root.cliVersion = parsed.version
        if (root.activeMode === "cloud") {
          root.cloudReady = parsed.cloudReady
        } else {
          root.iosReady = parsed.iosReady
          root.androidReady = parsed.androidReady
        }
      }
    }
  }

  Process {
    id: snapshotProc
    property int runId: 0
    property bool sawExit: false
    property string targetLabel: ""
    property string collected: ""
    property bool stdoutDone: false
    property bool procExited: false
    property int lastExitCode: -1
    onRunningChanged: {
      if (running) {
        runId = runId + 1
        sawExit = false
        collected = ""
        stdoutDone = false
        procExited = false
        lastExitCode = -1
      } else if (!sawExit) {
        var failedRun = runId
        Qt.callLater(function() {
          if (snapshotProc.runId !== failedRun || snapshotProc.sawExit || snapshotProc.running) return
          root.showStatus("phone binary not found on PATH", true)
        })
      }
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        snapshotProc.collected = text
        snapshotProc.stdoutDone = true
        snapshotProc.maybeFinish()
      }
    }
    onExited: function(exitCode) {
      snapshotProc.sawExit = true
      snapshotProc.lastExitCode = exitCode
      snapshotProc.procExited = true
      snapshotProc.maybeFinish()
    }
    function maybeFinish() {
      if (!procExited) return
      if (lastExitCode === 0 && !stdoutDone) return
      var raw = collected
      collected = ""
      var parsed = Model.parseSnapshotSummary(raw)
      if (lastExitCode === 0 && parsed.ok) {
        try {
          snapshotFile.setText(raw)
        } catch (e) {}
        root.showStatus(parsed.summary + " -> " + root.displayPath(root.snapshotPath), false)
      } else {
        root.showStatus(parsed.summary || ("Snapshot failed for " + targetLabel), true)
      }
    }
  }

  Process {
    id: actionProc
    property int runId: 0
    property bool sawExit: false
    property string pendingMessage: ""
    onRunningChanged: {
      if (running) {
        runId = runId + 1
        sawExit = false
      } else if (!sawExit) {
        var failedRun = runId
        Qt.callLater(function() {
          if (actionProc.runId !== failedRun || actionProc.sawExit || actionProc.running) return
          root.showStatus("phone binary not found on PATH", true)
          actionProc.pendingMessage = ""
        })
      }
    }
    onExited: function(exitCode) {
      actionProc.sawExit = true
      if (exitCode === 0) {
        root.showStatus(actionProc.pendingMessage || "Done", false)
      } else {
        root.showStatus("Command failed (exit " + String(exitCode) + ")", true)
      }
      actionProc.pendingMessage = ""
    }
  }

  Process {
    id: liveProc
    property int runId: 0
    property bool sawExit: false
    property string targetLabel: ""
    onRunningChanged: {
      if (running) {
        runId = runId + 1
        sawExit = false
      } else if (!sawExit) {
        var failedRun = runId
        Qt.callLater(function() {
          if (liveProc.runId !== failedRun || liveProc.sawExit || liveProc.running) return
          root.liveDeviceId = ""
          root.showStatus("phone binary not found on PATH", true)
        })
      }
    }
    onExited: function(exitCode) {
      liveProc.sawExit = true
      if (root.liveDeviceId !== "") {
        root.liveDeviceId = ""
        if (exitCode !== 0) {
          root.showStatus("phone live exited (code " + String(exitCode) + ")", true)
        }
      }
    }
  }

  Timer {
    interval: root.pollIntervalMs
    running: root.opened && root.pollActive
    repeat: true
    onTriggered: root.refresh()
  }

  Timer {
    id: idleTimer
    interval: 60000
    onTriggered: root.pollActive = false
  }

  Timer {
    id: statusTimer
    interval: 6000
    onTriggered: root.statusLine = ""
  }

  FileView {
    id: cacheFile
    path: root.cachePath
    watchChanges: false
    printErrors: false
    onLoaded: root.applyCache(text())
  }

  FileView {
    id: snapshotFile
    path: root.snapshotPath
    watchChanges: false
    printErrors: false
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: Model.barLabel(root.readyCount, root.showCount, root.vertical)
    fixedWidth: root.vertical ? -1 : (root.showCount && root.readyCount > 0 ? Style.space(42) : Style.space(27))
    fixedHeight: root.vertical ? Style.space(26) : -1
    tooltipText: Model.barTooltip(root.activeMode, root.readyCount, root.devices.length, root.cliMissing)
    onPressed: function() { root.toggle() }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(420))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (dy !== 0) root.moveCursor(dy)
        else if (dx !== 0) root.moveCursor(dx)
      }
      onActivateRequested: {
        var dev = root.selectedDevice()
        if (dev) root.toggleLive(dev)
      }
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        var key = String(t || "").toLowerCase()
        if (key === "r") root.userRefresh()
        else if (key === "c") root.toggleMode()
        else if (key === "s") {
          var dev = root.selectedDevice()
          if (dev) root.runSnapshot(dev)
        }
      }

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(10)

        // Header with mode toggle (Local | --cloud)
        Item {
          width: parent.width
          implicitHeight: Math.max(headerTitle.implicitHeight, modeControls.implicitHeight)

          Column {
            id: headerTitle
            anchors.left: parent.left
            anchors.right: modeControls.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Text {
              textFormat: Text.PlainText
              width: parent.width
              elide: Text.ElideRight
              text: root.cliVersion ? "phone-cli " + root.cliVersion : "phone-cli"
              color: root.panelForeground
              font.family: root.panelFontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }

            Text {
              textFormat: Text.PlainText
              width: parent.width
              elide: Text.ElideRight
              text: root.refreshing
                ? "Running phone devices..."
                : (root.activeMode === "cloud"
                  ? "--cloud · " + String(root.readyCount) + " ready"
                  : "local · " + String(root.readyCount) + " ready")
              color: Commons.Color.muted
              font.family: root.panelFontFamily
              font.pixelSize: Style.font.caption
            }
          }

          Row {
            id: modeControls
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            Button {
              text: "Local"
              fontSize: Style.font.caption
              foreground: root.panelForeground
              fontFamily: root.panelFontFamily
              bordered: true
              active: root.activeMode === "local"
              onClicked: root.setMode("local")
            }

            Button {
              text: "--cloud"
              fontSize: Style.font.caption
              foreground: root.panelForeground
              fontFamily: root.panelFontFamily
              bordered: true
              active: root.activeMode === "cloud"
              onClicked: root.setMode("cloud")
            }

            PanelActionButton {
              iconText: "󰑐"
              tooltipText: "Refresh devices and doctor (r)"
              foreground: root.panelForeground
              fontFamily: root.panelFontFamily
              onClicked: root.userRefresh()
            }
          }
        }

        // Doctor transport health strip
        Rectangle {
          width: parent.width
          implicitHeight: doctorRow.implicitHeight + Style.space(10)
          radius: Style.cornerRadius
          color: Style.hoverFillFor(root.panelForeground, Commons.Color.accent)

          Row {
            id: doctorRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Style.space(8)
            spacing: Style.space(10)

            Text {
              textFormat: Text.PlainText
              text: "doctor:"
              color: Commons.Color.muted
              font.family: root.panelFontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Text {
              visible: root.activeMode === "local"
              textFormat: Text.PlainText
              text: root.iosReady ? "● iOS OK" : "○ iOS idle"
              color: root.iosReady ? Commons.Color.accent : Commons.Color.muted
              font.family: root.panelFontFamily
              font.pixelSize: Style.font.caption
            }

            Text {
              visible: root.activeMode === "local"
              textFormat: Text.PlainText
              text: root.androidReady ? "● ADB OK" : "○ ADB idle"
              color: root.androidReady ? Commons.Color.accent : Commons.Color.muted
              font.family: root.panelFontFamily
              font.pixelSize: Style.font.caption
            }

            Text {
              visible: root.activeMode === "cloud"
              textFormat: Text.PlainText
              text: root.cloudReady ? "● Cloud OK" : "○ Export LUSOR_API_KEY"
              color: root.cloudReady ? Commons.Color.accent : Commons.Color.warning
              font.family: root.panelFontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }

        // Error notice
        Text {
          visible: root.listError !== ""
          textFormat: Text.PlainText
          width: parent.width
          wrapMode: Text.Wrap
          text: root.listError
          color: Commons.Color.warning
          font.family: root.panelFontFamily
          font.pixelSize: Style.font.caption
        }

        // Device rows
        Column {
          visible: root.devices.length > 0
          width: parent.width
          spacing: Style.space(6)

          Repeater {
            model: root.opened ? root.devices : []
            delegate: Rectangle {
              required property var modelData
              required property int index
              readonly property bool focused: root.cursorActive && root.selectedIndex === index
              readonly property bool isLive: root.liveDeviceId !== "" && root.liveDeviceId === modelData.id

              width: column.width
              implicitHeight: rowInner.implicitHeight + Style.space(12)
              radius: Style.cornerRadius
              color: focused || rowHover.containsMouse
                ? Style.hoverFillFor(root.panelForeground, Commons.Color.accent)
                : "transparent"
              border.width: focused ? 1 : 0
              border.color: Commons.Color.accent

              MouseArea {
                id: rowHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: {
                  root.cursorActive = true
                  root.selectedIndex = index
                }
                onClicked: {
                  root.selectedIndex = index
                  root.toggleLive(modelData)
                }
              }

              Item {
                id: rowInner
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(6)
                implicitHeight: Math.max(devMeta.implicitHeight, devActions.implicitHeight)

                Text {
                  id: devGlyph
                  textFormat: Text.PlainText
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: Model.platformIcon(modelData.platform)
                  color: root.stateColorFor(modelData)
                  font.family: root.panelFontFamily
                  font.pixelSize: Style.font.icon + Style.space(2)
                }

                Column {
                  id: devMeta
                  anchors.left: devGlyph.right
                  anchors.leftMargin: Style.space(8)
                  anchors.right: devActions.left
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(2)

                  Row {
                    width: parent.width
                    spacing: Style.space(6)

                    Text {
                      textFormat: Text.PlainText
                      text: modelData.label
                      elide: Text.ElideRight
                      width: Math.min(implicitWidth, parent.width - stateTag.implicitWidth - Style.space(6))
                      color: root.panelForeground
                      font.family: root.panelFontFamily
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                    }

                    Text {
                      id: stateTag
                      textFormat: Text.PlainText
                      text: isLive ? "live" : Model.deviceStateLabel(modelData)
                      color: isLive ? Commons.Color.accent : root.stateColorFor(modelData)
                      font.family: root.panelFontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }

                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    elide: Text.ElideRight
                    text: Model.deviceMetaLine(modelData)
                    color: Commons.Color.muted
                    font.family: root.panelFontFamily
                    font.pixelSize: Style.font.caption
                  }

                  Text {
                    visible: modelData.recoveryHint !== ""
                    textFormat: Text.PlainText
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: modelData.recoveryHint
                    color: Commons.Color.warning
                    font.family: root.panelFontFamily
                    font.pixelSize: Style.font.caption
                  }
                }

                Row {
                  id: devActions
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(2)

                  PanelActionButton {
                    visible: modelData.canAct
                    iconText: isLive ? "󰓛" : "󰻏"
                    tooltipText: isLive ? "Stop phone live" : "Launch phone live (Enter)"
                    foreground: root.panelForeground
                    fontFamily: root.panelFontFamily
                    onClicked: root.toggleLive(modelData)
                  }

                  PanelActionButton {
                    visible: modelData.canAct
                    iconText: "󰙅"
                    tooltipText: "Capture UI snapshot (s)"
                    foreground: root.panelForeground
                    fontFamily: root.panelFontFamily
                    onClicked: root.runSnapshot(modelData)
                  }

                  PanelActionButton {
                    visible: modelData.canAct
                    iconText: "󰄀"
                    tooltipText: "Save screenshot"
                    foreground: root.panelForeground
                    fontFamily: root.panelFontFamily
                    onClicked: root.runAction(modelData, "screenshot")
                  }

                  PanelActionButton {
                    visible: modelData.canAct
                    iconText: "󰋜"
                    tooltipText: "Press Home"
                    foreground: root.panelForeground
                    fontFamily: root.panelFontFamily
                    onClicked: root.runAction(modelData, "home")
                  }
                }
              }
            }
          }
        }

        // Empty state
        Text {
          visible: root.devices.length === 0 && !root.refreshing && root.listError === ""
          textFormat: Text.PlainText
          width: parent.width
          wrapMode: Text.Wrap
          text: root.activeMode === "cloud"
            ? "No cloud devices found. Export LUSOR_API_KEY in your environment and run phone doctor cloud."
            : "No local phones detected. Connect an iPhone (Wi-Fi, Tailscale, or USB) or Android device (Wi-Fi or USB), or toggle --cloud."
          color: Commons.Color.muted
          font.family: root.panelFontFamily
          font.pixelSize: Style.font.caption
        }

        // CLI status strip
        Rectangle {
          visible: root.statusLine !== ""
          width: parent.width
          implicitHeight: statusText.implicitHeight + Style.space(10)
          radius: Style.cornerRadius
          color: Style.hoverFillFor(root.statusIsError ? Commons.Color.urgent : Commons.Color.accent, root.panelForeground)

          Text {
            id: statusText
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Style.space(8)
            wrapMode: Text.Wrap
            text: root.statusLine
            color: root.statusIsError ? Commons.Color.urgent : root.panelForeground
            font.family: root.panelFontFamily
            font.pixelSize: Style.font.caption
          }
        }

        PanelSeparator {
          foreground: root.panelForeground
        }

        // Footer hint
        Text {
          textFormat: Text.PlainText
          width: parent.width
          elide: Text.ElideRight
          text: "↑↓ select · ↵ live view · s snapshot · c --cloud · r refresh · Esc close"
          color: Commons.Color.muted
          font.family: root.panelFontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}
