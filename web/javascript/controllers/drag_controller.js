import { Controller } from "@hotwired/stimulus"

// Drag and drop on the queue and calendar (design specifications/11-3).
// Every drop opens a page that previews the change before anything is
// saved: a reorder preview, "Add a copy for {account}?", or the reschedule
// confirmation. Each has a keyboard alternative (Move up/down, "Copy to
// another account…", "Reschedule…"). Uses the browser's own drag events.
export default class extends Controller {
  static targets = ["item", "zone", "status"]

  connect() {
    this.itemTargets.forEach((item) => { item.draggable = true })
  }

  start(event) {
    const item = event.currentTarget
    this.dragged = item
    item.classList.add("dragging")
    event.dataTransfer.effectAllowed = "move"
    event.dataTransfer.setData("text/plain", item.dataset.label || "")
    this.say(`Dragging ${item.dataset.label || "publication"}.`)
  }

  end() {
    this.dragged?.classList.remove("dragging")
    this.clear()
    this.dragged = null
  }

  over(event) {
    if (!this.dragged) return
    event.preventDefault()
    this.clear()
    const zone = event.currentTarget
    zone.classList.add("drop-here")
    const card = event.target.closest("[data-drag-target='item']")
    if (card && card !== this.dragged) {
      card.classList.add("drop-before")
      this.say(`Drop to place before ${card.dataset.label || "this publication"}.`)
    }
  }

  leave(event) {
    if (!event.currentTarget.contains(event.relatedTarget)) event.currentTarget.classList.remove("drop-here")
  }

  drop(event) {
    if (!this.dragged) return
    event.preventDefault()
    const zone = event.currentTarget
    const item = this.dragged
    const url = this.destination(item, zone, event.target.closest("[data-drag-target='item']"))
    this.end()
    if (url) window.Turbo ? Turbo.visit(url) : (window.location.href = url)
  }

  // Where a drop leads: a day (calendar), the same account (reorder) or another account (copy).
  destination(item, zone, card) {
    if (zone.dataset.date && item.dataset.rescheduleUrl) {
      return this.withParams(item.dataset.rescheduleUrl, { date: zone.dataset.date })
    }
    if (zone.dataset.accountId && zone.dataset.accountId !== item.dataset.accountId) {
      return item.dataset.copyUrl ? this.withParams(item.dataset.copyUrl, { account_id: zone.dataset.accountId }) : null
    }
    if (!item.dataset.moveUrl) return null
    if (card === item) return null
    const before = card?.dataset.entryId || "end"
    return this.withParams(item.dataset.moveUrl, { before })
  }

  withParams(url, params) {
    const result = new URL(url, window.location.href)
    Object.entries(params).forEach(([key, value]) => result.searchParams.set(key, value))
    return result.toString()
  }

  clear() {
    this.element.querySelectorAll(".drop-here, .drop-before").forEach((el) => el.classList.remove("drop-here", "drop-before"))
  }

  say(text) {
    if (this.hasStatusTarget) this.statusTarget.textContent = text
  }
}

//
// ============================================================================
// GLOSSARY: drag_controller.js
// ============================================================================
//
// drag_controller.js (this file)
//   static targets
//   connect()
//   start(event)
//   end()
//   over(event)
//   leave(event)
//   drop(event)
//   destination(item, zone, card)  Where a drop leads: a day (calendar), the same account (reorder) or another
//                             account (copy).
//   withParams(url, params)
//   clear()
//   say(text)
