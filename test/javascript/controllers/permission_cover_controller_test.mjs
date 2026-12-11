import { test } from "node:test"
import assert from "node:assert/strict"
import Cover from "../../../web/javascript/controllers/permission_cover_controller.js"

function row(permission, own, grantable = true) {
  const allow = { disabled: false, checked: own === "allow" }
  const deny = { disabled: false, checked: own !== "allow" }
  const classes = new Set()
  return {
    allow, deny,
    dataset: { coverPermission: permission, own, grantable: String(grantable) },
    classList: { toggle: (name, on) => (on ? classes.add(name) : classes.delete(name)), contains: (name) => classes.has(name) },
    querySelectorAll: () => [allow, deny]
  }
}

function controller(rows) {
  const element = {
    querySelectorAll: (selector) => rows.filter((r) => selector.includes(`"${r.dataset.coverPermission}"`))
  }
  return new Cover({ element })
}

test("allowing a permission for all accounts locks each account's row on Allow; Deny restores it", () => {
  const own = row("publish", "deny")
  const granted = row("publish", "allow")
  const other = row("view_social", "deny")
  const locked = row("publish", "deny", false)
  const cover = controller([own, granted, other, locked])

  cover.update({ target: { dataset: { permission: "publish" }, value: "allow" } })
  assert.deepEqual([own.allow.checked, own.allow.disabled, own.deny.disabled], [true, true, true])
  assert.ok(own.classList.contains("covered"))
  assert.equal(other.deny.checked, true)
  assert.equal(other.allow.disabled, false)
  assert.equal(locked.deny.checked, true)

  cover.update({ target: { dataset: { permission: "publish" }, value: "" } })
  assert.deepEqual([own.deny.checked, own.allow.disabled], [true, false])
  assert.equal(granted.allow.checked, true)
  assert.ok(!own.classList.contains("covered"))
})

// ============================================================================
// GLOSSARY: permission_cover_controller_test.mjs
// ============================================================================
//
// permission_cover_controller_test.mjs (this file)
//   row(permission, own, grantable = true)  A simulated account row with Allow and Deny radios.
//   controller(rows)          A permission cover controller around `rows`.
//   test "allowing a permission for all accounts locks each account's row on Allow; Deny restores it"
