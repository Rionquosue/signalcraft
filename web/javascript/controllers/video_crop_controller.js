import { Controller } from "@hotwired/stimulus"

const ratios = {
  landscape: "16 / 9",
  portrait: "9 / 16",
  square: "1 / 1",
  feed: "4 / 5"
}

export default class extends Controller {
  static targets = ["preset", "video", "position", "x", "y", "generate", "approve", "previewId", "result", "status"]
  static values = { url: String, state: String, saved: Object, approved: String }

  connect() {
    this.change()
    this.opened()
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  opened() {
    clearTimeout(this.timer)
    if (!this.element.open) return

    if (!this.videoTarget.hasAttribute("src")) {
      this.videoTarget.src = this.videoTarget.dataset.source
    }
    if (this.stateValue === "pending" && !this.polling) this.scheduleStatus()
  }

  scheduleStatus() {
    this.timer = setTimeout(() => this.readStatus(), 3000)
  }

  async readStatus() {
    this.polling = true
    try {
      const response = await fetch(this.urlValue, { headers: { Accept: "application/json" }, cache: "no-store" })
      if (!response.ok) {
        this.stateValue = "unavailable"
        return
      }
      const preview = await response.json()
      if (["preset", "x", "y"].some((key) => preview.framing?.[key] !== this.savedValue[key])) {
        this.stateValue = "stale"
        return
      }
      this.stateValue = preview.state
      if (preview.state === "ready") {
        this.previewIdTarget.value = preview.preview_id
        this.resultTarget.src = preview.url
      }
    } catch {
      this.stateValue = "unavailable"
    } finally {
      this.polling = false
      if (this.element.isConnected) {
        this.change()
        if (this.element.open && this.stateValue === "pending") this.scheduleStatus()
      }
    }
  }

  change() {
    const preset = this.presetTarget.value
    const ratio = ratios[preset]
    this.positionTarget.hidden = !ratio
    this.videoTarget.style.aspectRatio = ratio || "auto"
    const [width, height] = (ratio || ratios.landscape).split(" / ").map(Number)
    this.videoTarget.style.width = `min(100%, ${Math.min(28, 18 * width / height)}rem)`
    this.videoTarget.style.objectFit = ratio ? "cover" : "contain"
    this.videoTarget.style.objectPosition = `${this.xTarget.value}% ${this.yTarget.value}%`

    const saved = this.savedValue
    const changed = preset !== (saved.preset || "") ||
      (preset && (+this.xTarget.value !== saved.x || +this.yTarget.value !== saved.y))
    const ready = this.stateValue === "ready" && !changed
    const approved = ready && this.approvedValue === this.previewIdTarget.value
    this.generateTarget.disabled = !preset || (!changed && this.stateValue === "pending")
    this.approveTarget.disabled = !ready || approved
    this.resultTarget.hidden = !ready
    if (!ready && !this.resultTarget.paused) this.resultTarget.pause()

    if (changed) {
      this.statusTarget.textContent = preset ? "Generate a preview to review this framing." : "Save to use the original framing."
    } else if (approved) {
      this.statusTarget.textContent = "Crop approved for this destination."
    } else if (ready) {
      this.statusTarget.textContent = "Review the encoded crop, then choose Use this crop."
    } else if (this.stateValue === "stale") {
      this.statusTarget.textContent = "The crop changed in another tab. Reload to review it."
    } else if (this.stateValue === "pending") {
      this.statusTarget.textContent = "Generating the cropped preview…"
    } else {
      this.statusTarget.textContent = preset ? "The preview is unavailable. Generate it again or adjust the framing." : ""
    }
  }
}

//
// ============================================================================
// GLOSSARY: video_crop_controller.js
// ============================================================================
//
// video_crop_controller.js (this file)
//   ratios                    Crop presets as CSS aspect ratios.
//   static targets
//   static values
//   connect()
//   disconnect()
//   opened()                  Loads the video when the crop panel opens and resumes polling a pending preview.
//   scheduleStatus()
//   readStatus()              Polls the preview render; a different saved framing (another tab) makes it stale.
//   change()                  Shows the framing and enables Generate and Use this crop for the current state.
