import test from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const Model = require("../Model.js");

test("cleanId rejects flags, control chars, and empty strings", () => {
  assert.equal(Model.cleanId("  00008140-00112233  "), "00008140-00112233");
  assert.equal(Model.cleanId("--cloud"), "");
  assert.equal(Model.cleanId("abc\n123"), "");
  assert.equal(Model.cleanId(""), "");
});

test("buildDevicesArgv and buildDoctorArgv switch cleanly between local and --cloud", () => {
  assert.deepEqual(Model.buildDevicesArgv("local"), ["phone", "devices", "--json"]);
  assert.deepEqual(Model.buildDevicesArgv("cloud"), ["phone", "--cloud", "devices", "--json"]);
  assert.deepEqual(Model.buildDoctorArgv("local"), ["phone", "doctor", "--json"]);
  assert.deepEqual(Model.buildDoctorArgv("cloud"), ["phone", "--cloud", "doctor", "--json"]);
});

test("parseDevicesJson parses local and cloud phone-cli JSON envelopes", () => {
  const sample = JSON.stringify({
    ok: true,
    mode: "local",
    devices: [
      {
        id: "00008140-00112233",
        platform: "ios",
        deviceOs: "ios",
        state: "ready",
        transport: "wifi",
        name: "iPhone 17 Pro",
        driver: "native",
        ready: true,
      },
      {
        id: "R5CT1234",
        platform: "android",
        deviceOs: "android",
        state: "no permissions",
        transport: "usb",
        model: "Pixel 9 Pro",
        driver: "adb",
        ready: false,
        recoveryHint: "Add Android udev rules",
      },
    ],
  });

  const parsed = Model.parseDevicesJson(sample, "local");
  assert.equal(parsed.ok, true);
  assert.equal(parsed.devices.length, 2);
  assert.equal(parsed.devices[0].label, "iPhone 17 Pro");
  assert.equal(Model.deviceMetaLine(parsed.devices[0]), "ios · wifi · native");
  assert.equal(parsed.devices[0].canAct, true);
  assert.equal(parsed.devices[1].canAct, false);
  assert.equal(Model.deviceStateLabel(parsed.devices[1]), "no permissions");
  assert.equal(Model.countReady(parsed.devices), 1);

  const errRes = Model.parseDevicesJson(JSON.stringify({ ok: false, error: "LUSOR_API_KEY is not set" }), "cloud");
  assert.equal(errRes.ok, false);
  assert.match(errRes.error, /LUSOR_API_KEY/);
});

test("parseDoctorJson reads ready flags and version", () => {
  const raw = JSON.stringify({
    ok: true,
    version: "0.7.0",
    summary: "Ready for local phone control.",
    ready: { android: true, ios: true, macos: false, cloud: false },
  });
  const doc = Model.parseDoctorJson(raw);
  assert.equal(doc.ok, true);
  assert.equal(doc.version, "0.7.0");
  assert.equal(doc.iosReady, true);
  assert.equal(doc.androidReady, true);
  assert.equal(doc.cloudReady, false);
});

test("parseSnapshotSummary formats ref count and seq", () => {
  const raw = JSON.stringify({
    ok: true,
    screen: {
      seq: 18,
      elements: [{ ref: "e0" }, { ref: "e1" }, { ref: "e2" }],
    },
  });
  const snap = Model.parseSnapshotSummary(raw);
  assert.equal(snap.ok, true);
  assert.equal(snap.refCount, 3);
  assert.equal(snap.seq, 18);
  assert.equal(snap.summary, "snapshot saved (3 refs · seq 18)");
});

test("buildActionArgv builds safe argv for live, snapshot, screenshot, and press in local and --cloud modes", () => {
  const dev = { id: "pixel-9", canAct: true };
  assert.deepEqual(Model.buildActionArgv(dev, "live", "local", ""), ["phone", "--device", "pixel-9", "live", "--open"]);
  assert.deepEqual(Model.buildActionArgv(dev, "live", "cloud", ""), ["phone", "--cloud", "--device", "pixel-9", "live", "--open"]);
  assert.deepEqual(Model.buildActionArgv(dev, "snapshot", "local", ""), ["phone", "--device", "pixel-9", "snapshot", "-i", "--json"]);
  assert.deepEqual(Model.buildActionArgv(dev, "screenshot", "local", "/tmp/a.png"), ["phone", "--device", "pixel-9", "screenshot", "/tmp/a.png"]);
  assert.deepEqual(Model.buildActionArgv(dev, "home", "cloud", ""), ["phone", "--cloud", "--device", "pixel-9", "press", "home"]);
  assert.equal(Model.buildActionArgv(dev, "screenshot", "local", "--bad"), null);
  assert.equal(Model.buildActionArgv({ id: "--flag", canAct: true }, "live", "local", ""), null);
  assert.equal(Model.buildActionArgv({ id: "pixel-9", canAct: false }, "live", "local", ""), null);
});
