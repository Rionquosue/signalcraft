import { Application } from "@hotwired/stimulus"

const application = Application.start()

// Configure Stimulus development experience
application.debug = false
window.Stimulus   = application

export { application }

//
// ============================================================================
// GLOSSARY: application.js
// ============================================================================
//
// application.js (this file)
//   (no methods)
