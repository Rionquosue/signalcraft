// Loaded with `node --import` before the JavaScript tests: resolves the
// importmap name "@hotwired/stimulus" to the stand-in in this folder, so
// controllers load unchanged without a browser or npm packages.
import { registerHooks } from "node:module"

const STIMULUS = new URL("./stimulus.mjs", import.meta.url).href

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === "@hotwired/stimulus") return { url: STIMULUS, shortCircuit: true }
    return nextResolve(specifier, context)
  }
})

//
// ============================================================================
// GLOSSARY: register.mjs
// ============================================================================
//
// register.mjs (this file)
//   STIMULUS                  The stand-in Controller's URL.
//   registerHooks resolve     Sends "@hotwired/stimulus" to the stand-in; everything else resolves as usual.
