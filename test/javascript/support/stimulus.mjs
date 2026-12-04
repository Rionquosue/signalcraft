// A stand-in for @hotwired/stimulus's Controller, enough to run one
// controller outside a browser: it builds the `xTarget`, `hasXTarget` and
// `xValue` accessors from the class's static `targets` and `values` the way
// Stimulus does, from objects the test passes in.
const DEFAULTS = { String: "", Number: 0, Boolean: false, Array: [], Object: {} }

const capitalize = (name) => name[0].toUpperCase() + name.slice(1)

export class Controller {
  constructor({ element, targets = {}, values = {} } = {}) {
    this.element = element
    for (const name of this.constructor.targets || []) {
      Object.defineProperty(this, `${name}Target`, {
        get() {
          if (!(name in targets)) throw new Error(`Missing target element "${name}"`)
          return targets[name]
        }
      })
      Object.defineProperty(this, `has${capitalize(name)}Target`, { get: () => name in targets })
    }
    for (const [name, type] of Object.entries(this.constructor.values || {})) {
      const store = { value: name in values ? values[name] : DEFAULTS[type.name] }
      Object.defineProperty(this, `${name}Value`, {
        get: () => store.value,
        set: (value) => { store.value = value }
      })
    }
  }
}

//
// ============================================================================
// GLOSSARY: stimulus.mjs
// ============================================================================
//
// stimulus.mjs (this file)
//   DEFAULTS                  A value's default by its declared type, as in Stimulus.
//   capitalize(name)
//   Controller                Builds target and value accessors from the static declarations and the objects
//                             the test passes in.
