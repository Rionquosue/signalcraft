// Autosave on the New post page (design specifications/11-2; 05, Autosave):
// "Save draft" clicked while the first save is pending or under way must
// complete that draft, not make a second post.
import { test, beforeEach, afterEach, mock } from "node:test"
import assert from "node:assert/strict"

import AutosaveController from "../../../web/javascript/controllers/autosave_controller.js"

const CREATE_URL = "/posts?workspace_id=w1"

let fetches
let storage

// fetch() calls wait until the test answers them.
function answer(index, { status = 200, body = {} } = {}) {
  fetches[index].resolve({ status, ok: status >= 200 && status < 300, statusText: String(status), json: async () => body })
}

const created = {
  post_id: "p1", lock_version: 1, autosave_url: "/posts/p1/autosave", saved_at: "2026-12-04T10:00:00Z"
}

// Lets settled promises run their callbacks.
const settle = () => new Promise((resolve) => setImmediate(resolve))

// A form that runs its submit listeners like a browser and records the
// submits that went ahead.
function fakeForm() {
  const listeners = []
  const form = {
    listeners,
    sent: [],
    addEventListener(type, listener) { if (type === "submit") listeners.push(listener) },
    removeEventListener(type, listener) { listeners.splice(listeners.indexOf(listener) >>> 0, 1) },
    submit(submitter) {
      const event = { submitter, defaultPrevented: false, preventDefault() { this.defaultPrevented = true } }
      listeners.slice().forEach((listener) => listener(event))
      if (!event.defaultPrevented) form.sent.push(submitter)
      return event
    },
    requestSubmit(submitter) { form.submit(submitter) }
  }
  return form
}

function composer({ createUrl = CREATE_URL, url = "" } = {}) {
  const form = fakeForm()
  const targets = {
    field: { value: "" },
    status: { textContent: "", append() {} },
    postId: { value: "" }
  }
  const controller = new AutosaveController({
    element: { closest: (selector) => (selector === "form" ? form : null) },
    targets,
    values: { createUrl, url, param: "body", key: "autosave:new-post:w1", version: 0 }
  })
  controller.connect()
  return { controller, form, targets }
}

function type(page, text) {
  page.targets.field.value = text
  page.controller.changed()
}

beforeEach(() => {
  fetches = []
  storage = new Map()
  mock.timers.enable({ apis: ["setTimeout"] })
  globalThis.fetch = (url, options) => new Promise((resolve) => fetches.push({ url, options, resolve }))
  globalThis.window = {
    addEventListener() {},
    removeEventListener() {},
    sessionStorage: {
      getItem: (key) => (storage.has(key) ? storage.get(key) : null),
      setItem: (key, value) => storage.set(key, value),
      removeItem: (key) => storage.delete(key)
    }
  }
  globalThis.document = {
    querySelectorAll: () => [],
    querySelector: () => null,
    createElement: () => ({ addEventListener() {} })
  }
})

afterEach(() => {
  mock.timers.reset()
  delete globalThis.fetch
  delete globalThis.window
  delete globalThis.document
})

test("Save draft during the first save waits for it and submits the draft it created", async () => {
  const page = composer()
  type(page, "Hello")
  page.controller.blurred() // clicking the button takes focus from the text
  assert.equal(fetches.length, 1)
  assert.equal(fetches[0].url, CREATE_URL)

  const event = page.form.submit("save-draft")
  assert.ok(event.defaultPrevented, "held until the save answers")
  assert.deepEqual(page.form.sent, [])

  answer(0, { body: created })
  await settle()
  assert.deepEqual(page.form.sent, ["save-draft"])
  assert.equal(page.targets.postId.value, "p1", "the form names the draft")
  assert.equal(fetches.length, 1, "one post created")
})

test("Save draft before the typing pause saves at once, then submits", async () => {
  const page = composer()
  type(page, "Hello")
  assert.equal(fetches.length, 0, "the pause hasn't passed")

  assert.ok(page.form.submit("save-draft").defaultPrevented)
  assert.equal(fetches.length, 1, "saved without waiting for the pause")

  answer(0, { body: created })
  await settle()
  assert.deepEqual(page.form.sent, ["save-draft"])
  mock.timers.tick(2000)
  assert.equal(fetches.length, 1, "the pending pause save was cancelled")
})

test("a failed first save still lets the form submit", async () => {
  const page = composer()
  type(page, "Hello")
  page.controller.blurred()
  page.form.submit("save-draft")

  answer(0, { status: 500, body: { error: "boom" } })
  await settle()
  assert.deepEqual(page.form.sent, ["save-draft"], "the form creates the post itself")
  assert.equal(page.targets.postId.value, "")
})

test("with nothing unsaved, or once the draft exists, the form submits straight away", async () => {
  const page = composer()
  assert.equal(page.form.submit("save-draft").defaultPrevented, false)

  type(page, "Hello")
  mock.timers.tick(2000)
  answer(0, { body: created })
  await settle()
  assert.equal(page.form.submit("schedule").defaultPrevented, false)
  assert.deepEqual(page.form.sent, ["save-draft", "schedule"])
})

test("on an existing post's page the form is not held", () => {
  const page = composer({ createUrl: "", url: "/posts/p1/autosave" })
  type(page, "Edited")
  assert.equal(page.form.listeners.length, 0)
  page.controller.disconnect()
})

//
// ============================================================================
// GLOSSARY: autosave_controller_test.mjs
// ============================================================================
//
// autosave_controller_test.mjs (this file)
//   CREATE_URL
//   answer(index, { status, body })  Answers the index-th fetch() call.
//   created                   The New post page's first save response.
//   settle()                  Lets settled promises run their callbacks.
//   fakeForm()                A form that runs its submit listeners like a browser and records the submits
//                             that went ahead.
//   composer({ createUrl, url })  A connected controller with its form and targets.
//   type(page, text)
//   test "Save draft during the first save waits for it and submits the draft it created"
//   test "Save draft before the typing pause saves at once, then submits"
//   test "a failed first save still lets the form submit"
//   test "with nothing unsaved, or once the draft exists, the form submits straight away"
//   test "on an existing post's page the form is not held"
