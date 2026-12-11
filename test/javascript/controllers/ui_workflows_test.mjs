import { test, mock } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { runInNewContext } from "node:vm"
import Crop from "../../../web/javascript/controllers/video_crop_controller.js"
import Upload from "../../../web/javascript/controllers/upload_controller.js"
import Carousel from "../../../web/javascript/controllers/draft_carousel_controller.js"
import AutoSubmit from "../../../web/javascript/controllers/submit_on_change_controller.js"

const framing = { preset: "portrait", x: 100, y: 50 }

function cropController() {
  return new Crop({
    element: { isConnected: true, open: true },
    targets: {
      preset: { value: framing.preset }, x: { value: "100" }, y: { value: "50" },
      video: { style: {} }, position: {}, status: {}, previewId: {},
      result: { paused: true }, approve: {}, generate: {}
    },
    values: { saved: framing, state: "pending", url: "/post_targets/t/crop_preview?asset_id=a" }
  })
}

test("crop polls for the exact saved framing and requires a new render after a slider change", async () => {
  const crop = cropController()
  const fetch = mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(url, crop.urlValue)
    assert.equal(options.cache, "no-store")
    return { ok: true, json: async () => ({ state: "ready", framing, preview_id: "p", url: "/media/p" }) }
  })
  try {
    crop.change()
    assert.equal(crop.approveTarget.disabled, true)
    await crop.readStatus()
    assert.equal(crop.resultTarget.src, "/media/p")
    assert.equal(crop.previewIdTarget.value, "p")
    assert.equal(crop.approveTarget.disabled, false)
    crop.xTarget.value = "0"
    crop.change()
    assert.equal(crop.resultTarget.hidden, true)
    assert.equal(crop.approveTarget.disabled, true)
    assert.equal(crop.generateTarget.disabled, false)
  } finally {
    fetch.mock.restore()
  }
})

test("crop polling declines a render from another tab", async () => {
  const crop = cropController()
  const fetch = mock.method(globalThis, "fetch", async () => ({
    ok: true, json: async () => ({ state: "ready", framing: { ...framing, x: 0 }, preview_id: "other", url: "/media/other" })
  }))
  try {
    await crop.readStatus()
    assert.equal(crop.stateValue, "stale")
    assert.equal(crop.resultTarget.hidden, true)
    assert.equal(crop.approveTarget.disabled, true)
    assert.match(crop.statusTarget.textContent, /another tab/)
  } finally {
    fetch.mock.restore()
  }
})

test("upload controls resume missing chunks or replay only completion if the server already committed", async () => {
  for (const completed of [false, true]) {
    const calls = []
    const storage = new Map()
    const file = new File(["abcdefghij"], "clip.mp4", { lastModified: 1, type: "video/mp4" })
    const controller = new Upload({
      values: { workspace: "w", createUrl: "/uploads", folder: "clips" },
      targets: { input: { files: [file] }, status: {}, progress: {} }
    })
    storage.set(controller.key(file), "saved")
    const previous = Object.fromEntries(["document", "window", "localStorage"].map((key) =>
      [key, Object.getOwnPropertyDescriptor(globalThis, key)]))
    for (const [key, value] of Object.entries({
      document: { querySelector: () => ({ content: "csrf" }) },
      window: { location: { reload: () => calls.push("reload") } },
      localStorage: { getItem: key => storage.get(key), removeItem: key => storage.delete(key) }
    })) Object.defineProperty(globalThis, key, { configurable: true, value })
    const fetch = mock.method(globalThis, "fetch", async (url, options) => {
      assert.equal(options.headers["X-CSRF-Token"], "csrf")
      calls.push(url)
      if (url.endsWith("/saved")) return Response.json({ id: "saved", chunk_size: 4, expected_chunks: 3, received: [0, 2], completed })
      if (url.includes("/chunks/")) {
        assert.equal(options.method, "PUT")
        assert.equal(await options.body.text(), "efgh")
        return new Response(null, { status: 201 })
      }
      assert.equal(options.method, "POST")
      assert.deepEqual(JSON.parse(options.body), { folder: "clips" })
      return Response.json({ state: "validating" })
    })
    try {
      await controller.start()
      assert.deepEqual(calls, completed ? ["/uploads/saved", "/uploads/saved/complete", "reload"] :
        ["/uploads/saved", "/uploads/saved/chunks/1", "/uploads/saved/complete", "reload"])
      assert.equal(storage.size, 0)
      assert.equal(controller.inputTarget.disabled, false)
    } finally {
      fetch.mock.restore()
      for (const [key, descriptor] of Object.entries(previous)) {
        if (descriptor) Object.defineProperty(globalThis, key, descriptor)
        else delete globalThis[key]
      }
    }
  }
})

test("the month selector submits its form and the draft carousel clamps swipe and button navigation", () => {
  const form = new AutoSubmit()
  let submissions = 0
  form.element = { requestSubmit: () => submissions++ }
  form.submit()
  assert.equal(submissions, 1)

  const viewport = { children: [{}, {}, {}], clientWidth: 200, scrollLeft: -120,
    scrollTo(options) { this.scrollLeft = options.left } }
  const carousel = new Carousel({
    targets: { controls: {}, viewport, previous: {}, next: {}, position: {} }
  })
  carousel.connect()
  assert.equal(carousel.positionTarget.textContent, "1 / 3")
  assert.equal(carousel.previousTarget.disabled, true)
  carousel.next()
  carousel.update()
  assert.equal(carousel.positionTarget.textContent, "2 / 3")
  viewport.scrollLeft = 540
  carousel.update()
  assert.equal(carousel.positionTarget.textContent, "3 / 3")
  assert.equal(carousel.nextTarget.disabled, true)
})

test("theme switch synchronizes both menus and reapplies the stored preference", () => {
  const listeners = {}
  const root = { dataset: {} }
  const buttons = Array.from({ length: 2 }, () => ({ hidden: true, setAttribute(name, value) { this[name] = value } }))
  const store = new Map()
  runInNewContext(readFileSync(new URL("../../../web/javascript/theme.js", import.meta.url), "utf8"), {
    document: { documentElement: root, querySelectorAll: () => buttons, addEventListener: (name, fn) => listeners[name] = fn },
    window: { matchMedia: () => ({ matches: true, addEventListener() {} }), addEventListener: (name, fn) => listeners[name] = fn },
    localStorage: { getItem: key => store.get(key), setItem: (key, value) => store.set(key, value) }
  })
  listeners.DOMContentLoaded()
  assert.deepEqual(buttons.map(button => button["aria-pressed"]), ["true", "true"])
  listeners.click({ target: { closest: () => buttons[0] } })
  assert.equal(root.dataset.theme, "light")
  assert.equal(store.get("signalcraft.theme"), "light")
  listeners.storage({ key: "signalcraft.theme", newValue: "dark" })
  listeners["turbo:load"]()
  assert.deepEqual(buttons.map(button => button["aria-pressed"]), ["true", "true"])
})


// ============================================================================
// GLOSSARY: ui_workflows_test.mjs
// ============================================================================
//
// ui_workflows_test.mjs (this file)
//   framing                   The saved crop the simulated controller starts from.
//   cropController()          Builds a crop controller with simulated browser targets.
//   test cases                Exercise the controls and the requests they make.
