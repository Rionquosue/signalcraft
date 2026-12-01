import { Controller } from "@hotwired/stimulus"

// "Insert store link" (design specifications/11-1): inserts a product URL at
// the cursor of the chosen text field and tells autosave the text changed.
export default class extends Controller {
  static targets = ["filter", "item"]
  static values = { field: String }

  insert(event) {
    const field = document.getElementById(this.fieldValue)
    if (!field) return

    const url = event.currentTarget.dataset.url
    const start = field.selectionStart ?? field.value.length
    const end = field.selectionEnd ?? start
    const before = field.value.slice(0, start)
    const spacer = before && !/\s$/.test(before) ? " " : ""
    field.value = `${before}${spacer}${url}${field.value.slice(end)}`
    field.focus()
    const caret = start + spacer.length + url.length
    field.setSelectionRange(caret, caret)
    field.dispatchEvent(new Event("input", { bubbles: true }))
    this.element.open = false
  }

  filter() {
    const query = this.filterTarget.value.trim().toLowerCase()
    this.itemTargets.forEach((item) => { item.hidden = query !== "" && !item.dataset.name.includes(query) })
  }
}

//
// ============================================================================
// GLOSSARY: insert_link_controller.js
// ============================================================================
//
// insert_link_controller.js (this file)
//   static targets
//   static values
//   insert(event)
//   filter()
