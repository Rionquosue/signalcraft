// Apply the saved theme before the stylesheet renders and synchronize both navigation switches.
(() => {
  const key = "signalcraft.theme"
  const toggle = "[data-theme-toggle]"
  const root = document.documentElement
  const system = window.matchMedia("(prefers-color-scheme: dark)")
  let current = "system"

  const dark = () => current === "system" ? system.matches : current === "dark"

  function apply(value) {
    current = value === "light" || value === "dark" ? value : "system"
    if (current === "system") delete root.dataset.theme
    else root.dataset.theme = current
  }

  function updateSwitches() {
    document.querySelectorAll(toggle).forEach((button) => {
      button.setAttribute("aria-pressed", String(dark()))
      button.hidden = false
    })
  }

  try { apply(localStorage.getItem(key)) } catch { /* Follow the system when storage is unavailable. */ }

  document.addEventListener("click", (event) => {
    if (!event.target.closest?.(toggle)) return
    apply(dark() ? "light" : "dark")
    updateSwitches()
    try { localStorage.setItem(key, current) } catch { /* Keep the selection for this page. */ }
  })
  document.addEventListener("DOMContentLoaded", updateSwitches)
  document.addEventListener("turbo:load", updateSwitches)
  system.addEventListener("change", updateSwitches)
  window.addEventListener("storage", (event) => {
    if (event.key !== key && event.key !== null) return
    apply(event.newValue)
    updateSwitches()
  })
})()

//
// ============================================================================
// GLOSSARY: theme.js
// ============================================================================
//
// theme.js (this file)
//   key                       Local storage key of the chosen theme.
//   dark()                    Whether the page currently shows the dark theme.
//   apply(value)              Sets "light" or "dark", or follows the system for anything else.
//   updateSwitches()          Marks each theme switch pressed while the dark theme shows.
