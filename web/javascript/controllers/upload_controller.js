import { Controller } from "@hotwired/stimulus"

// Chunked, resumable uploads (design specifications/02 and 05, Media
// upload). Progress is real transferred bytes. An interrupted upload resumes
// from the last stored chunk when the same file is chosen again, even after
// a reload, because the session ID is remembered per file in this browser.
export default class extends Controller {
  static targets = ["input", "status", "progress"]
  static values = { workspace: String, createUrl: String, folder: String }

  async start() {
    const file = this.inputTarget.files[0]
    if (!file) return
    this.inputTarget.disabled = true
    try {
      const session = await this.session(file)
      if (!session.completed) await this.send(file, session)
      this.say("Checking media…")
      // The library folder being viewed, if any (11-4).
      await this.request(`${this.createUrlValue}/${session.id}/complete`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ folder: this.folderValue })
      })
      this.forget(file)
      window.Turbo ? Turbo.visit(window.location.href, { action: "replace" }) : window.location.reload()
    } catch (error) {
      this.say(`Upload paused · ${error.message} Choose the same file to resume.`)
    } finally {
      this.inputTarget.disabled = false
      this.inputTarget.value = ""
    }
  }

  async session(file) {
    const known = this.remembered(file)
    if (known) {
      const response = await fetch(`${this.createUrlValue}/${known}`, { headers: this.headers() })
      if (response.ok) return response.json()
    }
    const session = await this.request(this.createUrlValue, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ workspace_id: this.workspaceValue, byte_size: file.size, content_type: file.type,
                             filename: file.name })
    })
    this.remember(file, session.id)
    return session
  }

  async send(file, session) {
    const received = new Set(session.received || [])
    let sent = received.size * session.chunk_size
    this.progressTarget.hidden = false
    for (let seq = 0; seq < session.expected_chunks; seq++) {
      this.show(Math.min(sent, file.size), file.size)
      if (received.has(seq)) continue
      const chunk = file.slice(seq * session.chunk_size, (seq + 1) * session.chunk_size)
      await this.request(`${this.createUrlValue}/${session.id}/chunks/${seq}`, {
        method: "PUT", headers: { "Content-Type": "application/octet-stream" }, body: chunk
      })
      sent += chunk.size
    }
    this.show(file.size, file.size)
  }

  async request(url, options) {
    const response = await fetch(url, { ...options, headers: { ...this.headers(), ...(options.headers || {}) } })
    const text = await response.text()
    let body = {}
    if (text) {
      try {
        body = JSON.parse(text)
      } catch {
        throw new Error("The connection was interrupted.")
      }
    }
    if (!response.ok) throw new Error(body.error || "The connection was interrupted.")
    return body
  }

  headers() {
    const token = document.querySelector("meta[name=csrf-token]")?.content
    return { "Accept": "application/json", "X-CSRF-Token": token }
  }

  show(done, total) {
    const percent = Math.floor((done / total) * 100)
    this.progressTarget.value = percent
    this.say(`Uploading… ${percent}%`)
  }

  say(text) { this.statusTarget.textContent = text }

  key(file) { return `signalcraft-upload:${this.workspaceValue}:${file.name}:${file.size}:${file.lastModified}` }
  remembered(file) { try { return localStorage.getItem(this.key(file)) } catch { return null } }
  remember(file, id) { try { localStorage.setItem(this.key(file), id) } catch {} }
  forget(file) { try { localStorage.removeItem(this.key(file)) } catch {} }
}

//
// ============================================================================
// GLOSSARY: upload_controller.js
// ============================================================================
//
// upload_controller.js (this file)
//   static targets
//   static values
//   start()
//   session(file)
//   send(file, session)
//   request(url, options)
//   headers()
//   show(done, total)
//   say(text)
//   key(file)
//   remembered(file)
//   remember(file, id)
//   forget(file)
