import { Controller } from "@hotwired/stimulus"

// Permission group editor: while an account permission is allowed under All
// accounts, each account's row for it shows Allow and is locked (a locked row
// submits nothing). Switching All accounts back to Deny unlocks the rows and
// restores the level each account had when the page loaded.
export default class extends Controller {
  update(event) {
    const permission = event.target.dataset.permission
    const covered = event.target.value === "allow"
    for (const row of this.element.querySelectorAll(`tr[data-cover-permission="${permission}"]`)) {
      if (row.dataset.grantable !== "true") continue

      const [allow, deny] = row.querySelectorAll("input[type=radio]")
      allow.disabled = covered
      deny.disabled = covered
      if (covered) allow.checked = true
      else (row.dataset.own === "allow" ? allow : deny).checked = true
      row.classList.toggle("covered", covered)
    }
  }
}

//
// ============================================================================
// GLOSSARY: permission_cover_controller.js
// ============================================================================
//
// permission_cover_controller.js (this file)
//   update(event)             Locks or unlocks each account's row when its All accounts level changes.
