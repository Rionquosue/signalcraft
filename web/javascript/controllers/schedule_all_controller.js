import { Controller } from "@hotwired/stimulus"

// "Use this time for all" (design specifications/11-2): switches every
// editable row of the schedule table to Fixed time at one date and time and
// says which rows changed. Nothing is saved until the form is submitted.
export default class extends Controller {
  static targets = ["time", "message"]

  apply() {
    const value = this.timeTarget.value
    if (!value) { this.messageTarget.textContent = "Choose a date and time first."; return }

    const changed = []
    this.element.closest("form").querySelectorAll("tr[data-schedule-row]").forEach((row) => {
      const mode = row.querySelector("select[id$='_mode']")
      const time = row.querySelector("input[id$='_local_at']")
      if (!mode || !time) return

      mode.value = "manual"
      time.value = value
      row.classList.add("changed")
      changed.push(row.dataset.scheduleRow)
    })
    this.messageTarget.textContent = changed.length
      ? `${changed.join(", ")} set to Fixed time. Save or schedule to keep this.`
      : "No rows can be changed."
  }
}

//
// ============================================================================
// GLOSSARY: schedule_all_controller.js
// ============================================================================
//
// schedule_all_controller.js (this file)
//   static targets
//   apply()
