import { Controller } from "@hotwired/stimulus"

// "/" focuses the top-bar search unless you're typing somewhere (11-7).
export default class extends Controller {
  static targets = ["input"]

  connect() {
    this.handler = (event) => {
      const typing = event.target.closest("input, textarea, select, [contenteditable]")
      if (event.key === "/" && !typing && !event.metaKey && !event.ctrlKey && !event.altKey) {
        event.preventDefault()
        this.inputTarget.focus()
      }
    }
    document.addEventListener("keydown", this.handler)
  }

  disconnect() { document.removeEventListener("keydown", this.handler) }
}

//
// ============================================================================
// GLOSSARY: search_shortcut_controller.js
// ============================================================================
//
// search_shortcut_controller.js (this file)
//   static targets
//   connect()
//   disconnect()
