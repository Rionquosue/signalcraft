import { Controller } from "@hotwired/stimulus"

// Remembers the queue page's view and account filter in this browser
// (design specifications/11-3, Queue page controls) and restores them when
// the page is opened without any. Storage may be unavailable; the page then
// works the same without remembering.
export default class extends Controller {
  static values = { key: String }

  connect() {
    const url = new URL(window.location.href)
    if (url.searchParams.has("view") || url.searchParams.has("accounts[]")) return

    const saved = this.read()
    if (saved && saved !== url.search) window.Turbo?.visit(`${url.pathname}${saved}`, { action: "replace" })
  }

  // Saves the query of the view link clicked or the filter form submitted.
  remember(event) {
    const target = event.currentTarget
    const url = target.tagName === "FORM"
      ? new URL(`${target.action}?${new URLSearchParams(new FormData(target))}`, window.location.href)
      : new URL(target.href, window.location.href)
    this.write(url.search)
  }

  forget() {
    try { window.localStorage.removeItem(this.keyValue) } catch (_) { /* storage unavailable */ }
  }

  read() {
    try { return window.localStorage.getItem(this.keyValue) } catch (_) { return null }
  }

  write(search) {
    try { window.localStorage.setItem(this.keyValue, search) } catch (_) { /* storage unavailable */ }
  }
}

//
// ============================================================================
// GLOSSARY: queue_view_controller.js
// ============================================================================
//
// queue_view_controller.js (this file)
//   static values
//   connect()
//   remember(event)           Saves the query of the view link clicked or the filter form submitted.
//   forget()
//   read()
//   write(search)
