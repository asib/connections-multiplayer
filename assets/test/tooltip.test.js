// Tests for the TooltipHook, run with `npm test --prefix assets`.
//
// Node has no DOM, so these stand in fakes for the few parts of it, and of
// Popper, that the hook uses.

import { test } from "node:test";
import assert from "node:assert/strict";
import { createTooltipHook } from "../js/tooltip.js";

class FakeElement {
  attributes = new Map();
  listeners = {};
  hovered = false;

  setAttribute(name, value) {
    this.attributes.set(name, value);
  }

  removeAttribute(name) {
    this.attributes.delete(name);
  }

  hasAttribute(name) {
    return this.attributes.has(name);
  }

  matches(selector) {
    return selector === ":hover" && this.hovered;
  }

  addEventListener(type, listener) {
    (this.listeners[type] ??= []).push(listener);
  }

  removeEventListener(type, listener) {
    this.listeners[type] = (this.listeners[type] ?? []).filter((l) => l !== listener);
  }

  dispatch(type) {
    (this.listeners[type] ?? []).forEach((listener) => listener({ type }));
  }
}

function mountTooltip() {
  const parent = new FakeElement();
  const el = new FakeElement();
  el.parentElement = parent;
  const createPopper = () => ({ update() {}, destroy() {} });
  const hook = { ...createTooltipHook({ createPopper }), el };
  hook.mounted();
  return { hook, parent, el };
}

// What LiveView does to a tooltip element when the element's parent
// re-renders: LiveView removes the attributes the server didn't render, then
// calls updated().
function patch({ hook, el }) {
  el.removeAttribute("data-show");
  hook.updated();
}

test("a showing tooltip shows again after LiveView patches it", () => {
  const tooltip = mountTooltip();
  tooltip.parent.dispatch("mouseenter");
  assert.ok(tooltip.el.hasAttribute("data-show"));

  patch(tooltip);

  assert.ok(tooltip.el.hasAttribute("data-show"));
});

test("a hidden tooltip stays hidden after LiveView patches it", () => {
  const tooltip = mountTooltip();
  tooltip.parent.dispatch("mouseenter");
  tooltip.parent.dispatch("mouseleave");

  patch(tooltip);

  assert.ok(!tooltip.el.hasAttribute("data-show"));
});
