import { Controller } from "@hotwired/stimulus"

// Submits the form as soon as the user changes the bound field.
export default class extends Controller {
  submit() {
    this.element.requestSubmit()
  }
}

//
// ============================================================================
// GLOSSARY: submit_on_change_controller.js
// ============================================================================
//
// submit_on_change_controller.js (this file)
//   submit()                  Submits the form as soon as the user changes the bound field.
