// Import and register all your controllers from the importmap via controllers/**/*_controller
import { application } from "controllers/application"
import { eagerLoadControllersFrom } from "@hotwired/stimulus-loading"
eagerLoadControllersFrom("controllers", application)

//
// ============================================================================
// GLOSSARY: index.js
// ============================================================================
//
// index.js (this file)
//   (no methods)              Import and register all your controllers from the importmap via
//                             controllers/**/*_controller
