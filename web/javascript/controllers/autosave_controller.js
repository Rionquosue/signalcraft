import { Controller } from "@hotwired/stimulus"

// Autosave for the composer's text fields (design specifications/11-2):
// saves 2 seconds after typing stops and when the field loses focus, shows
// Saving… / Saved / Save failed · Retry, keeps unsaved text for this session,
// warns before leaving with unsaved changes, and disables scheduling until
// every field is saved. A stale version shows the latest text instead of
// overwriting it. On the New post page a submit waits for the first save,
// so the form names the draft it created instead of making a second post.
const busy = new Set()

function updateGates() {
  document.querySelectorAll("[data-autosave-gate]").forEach((button) => {
    button.disabled = busy.size > 0
  })
}

export default class extends Controller {
  static targets = ["field", "status", "conflict", "latest", "postId"]
  static values = { url: String, version: Number, param: String, key: String, createUrl: String }

  connect() {
    this.dirty = false
    this.failed = false
    this.unload = (event) => { if (this.dirty || this.failed) { event.preventDefault(); event.returnValue = "" } }
    window.addEventListener("beforeunload", this.unload)
    this.form = this.createUrlValue ? this.element.closest("form") : null
    this.submitted = (event) => this.holdSubmit(event)
    this.form?.addEventListener("submit", this.submitted)
    const kept = this.read()
    if (kept !== null && kept !== this.fieldTarget.value) {
      this.fieldTarget.value = kept
      this.changed()
    }
  }

  disconnect() {
    clearTimeout(this.timer)
    window.removeEventListener("beforeunload", this.unload)
    this.form?.removeEventListener("submit", this.submitted)
    busy.delete(this)
    updateGates()
  }

  changed() {
    this.dirty = true
    this.write(this.fieldTarget.value)
    this.mark(true)
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.save(), 2000)
  }

  blurred() {
    if (this.dirty) { clearTimeout(this.timer); this.save() }
  }

  // A submit while the first save is pending or under way waits for it, then
  // goes ahead with the draft's ID (or without it, if the save failed).
  holdSubmit(event) {
    if (this.released || this.urlValue || !(this.saving || this.dirty)) return
    event.preventDefault()
    clearTimeout(this.timer)
    const submitter = event.submitter
    const saved = this.saving ? this.inflight : this.save()
    Promise.resolve(saved).finally(() => {
      this.released = true
      window.removeEventListener("beforeunload", this.unload)
      this.form.requestSubmit(submitter)
    })
  }

  save() {
    if (this.saving) { this.again = true; return this.inflight }
    this.inflight = this.send()
    return this.inflight
  }

  async send() {
    this.saving = true
    this.show("Saving…")
    const value = this.fieldTarget.value
    try {
      // The New post page: the first save creates the draft (11-2).
      const creating = !this.urlValue && this.createUrlValue
      const response = await fetch(creating ? this.createUrlValue : this.urlValue, {
        method: creating ? "POST" : "PATCH",
        headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": this.csrf() },
        body: JSON.stringify(this.payload(value)),
        credentials: "same-origin"
      })
      const data = await response.json().catch(() => ({}))
      if (response.status === 409) return this.conflicted(data)
      if (!response.ok) throw new Error(data.error || response.statusText)

      this.versionValue = data.lock_version
      if (data.autosave_url) {
        this.urlValue = data.autosave_url
        if (this.hasPostIdTarget) this.postIdTarget.value = data.post_id
      }
      this.failed = false
      if (this.fieldTarget.value === value) { this.dirty = false; this.forget() }
      this.mark(this.dirty)
      const time = new Date(data.saved_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })
      this.show(`Saved ${time}`)
    } catch (_) {
      this.failed = true
      this.mark(true)
      this.show("Save failed", true)
    } finally {
      this.saving = false
      if (this.again) { this.again = false; this.save() }
    }
  }

  retry() { this.save() }

  // The latest version replaces this field's text.
  useLatest() {
    this.fieldTarget.value = this.latest
    this.resolve()
    this.dirty = false
    this.forget()
    this.mark(false)
    this.show("Showing the latest version")
  }

  // This field's text is saved over the latest version.
  keepMine() {
    this.resolve()
    this.save()
  }

  conflicted(data) {
    this.latest = data.body ?? ""
    this.versionValue = data.lock_version
    if (this.hasLatestTarget) this.latestTarget.textContent = this.latest
    if (this.hasConflictTarget) this.conflictTarget.hidden = false
    this.failed = true
    this.mark(true)
    this.show("This post changed in another tab or by someone else. Review the latest version.")
  }

  resolve() {
    if (this.hasConflictTarget) this.conflictTarget.hidden = true
    this.failed = false
  }

  payload(value) {
    const body = { lock_version: this.versionValue }
    const path = this.paramValue.split(".")
    let node = body
    path.slice(0, -1).forEach((key) => { node = node[key] = node[key] || {} })
    node[path[path.length - 1]] = value
    return body
  }

  mark(pending) {
    if (pending) busy.add(this); else busy.delete(this)
    updateGates()
  }

  show(text, retry = false) {
    if (!this.hasStatusTarget) return
    this.statusTarget.textContent = text
    if (retry) {
      const button = document.createElement("button")
      button.type = "button"
      button.className = "linkbutton"
      button.textContent = " · Retry"
      button.addEventListener("click", () => this.retry())
      this.statusTarget.append(button)
    }
  }

  csrf() { return document.querySelector("meta[name=csrf-token]")?.content || "" }

  read() { try { return window.sessionStorage.getItem(this.keyValue) } catch (_) { return null } }
  write(value) { try { window.sessionStorage.setItem(this.keyValue, value) } catch (_) { /* unavailable */ } }
  forget() { try { window.sessionStorage.removeItem(this.keyValue) } catch (_) { /* unavailable */ } }
}

//
// ============================================================================
// GLOSSARY: autosave_controller.js
// ============================================================================
//
// autosave_controller.js (this file)
//   busy                      Autosaves under way on the page; buttons marked data-autosave-gate wait for them.
//   updateGates()
//   static targets
//   static values
//   connect()
//   disconnect()
//   changed()
//   blurred()
//   holdSubmit(event)         A submit while the first save is pending or under way waits for it, then goes
//                             ahead with the draft's ID (or without it, if the save failed).
//   save()                    Saves now, or after the save under way; returns that save.
//   send()
//   retry()
//   useLatest()               The latest version replaces this field's text.
//   keepMine()                This field's text is saved over the latest version.
//   conflicted(data)
//   resolve()
//   payload(value)
//   mark(pending)
//   show(text, retry = false)
//   csrf()
//   read()
//   write(value)
//   forget()
