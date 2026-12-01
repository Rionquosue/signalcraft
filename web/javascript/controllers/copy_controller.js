import { Controller } from "@hotwired/stimulus"

// Copies a link's text to the clipboard and says so.
export default class extends Controller {
  static targets = ["source"]

  async copy(event) {
    const button = event.currentTarget
    try {
      await navigator.clipboard.writeText(this.sourceTarget.textContent.trim())
      button.textContent = "Copied"
    } catch (_) {
      button.textContent = "Select and copy the link"
    }
    setTimeout(() => { button.textContent = "Copy" }, 2000)
  }
}

//
// ============================================================================
// GLOSSARY: copy_controller.js
// ============================================================================
//
// copy_controller.js (this file)
//   static targets
//   copy(event)
