import { Controller } from "@hotwired/stimulus"

// Keeps the previous and next controls synchronized with the swipeable attachment strip.
export default class extends Controller {
  static targets = ["viewport", "controls", "previous", "next", "position"]

  connect() {
    if (!this.hasControlsTarget) return
    this.controlsTarget.hidden = false
    this.update()
  }

  previous() {
    this.move(-1)
  }

  next() {
    this.move(1)
  }

  update() {
    if (!this.hasControlsTarget) return
    const index = this.index
    const count = this.viewportTarget.children.length
    this.previousTarget.disabled = index === 0
    this.nextTarget.disabled = index === count - 1
    const position = `${index + 1} / ${count}`
    if (this.positionTarget.textContent !== position) this.positionTarget.textContent = position
  }

  move(step) {
    const viewport = this.viewportTarget
    viewport.scrollTo({ left: this.clamp(this.index + step) * viewport.clientWidth })
  }

  get index() {
    const viewport = this.viewportTarget
    return viewport.clientWidth ? this.clamp(Math.round(viewport.scrollLeft / viewport.clientWidth)) : 0
  }

  clamp(index) {
    return Math.max(0, Math.min(index, this.viewportTarget.children.length - 1))
  }
}

//
// ============================================================================
// GLOSSARY: draft_carousel_controller.js
// ============================================================================
//
// draft_carousel_controller.js (this file)
//   static targets
//   connect()
//   previous()
//   next()
//   update()
//   move(step)
//   get index
//   clamp(index)
