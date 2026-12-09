// Tooltips that show while the pointer is over, or the focus is in, the
// tooltip element's parent. Popper positions each tooltip below its parent.

export class Tooltip {
  showEvents = ['mouseenter', 'focus'];
  hideEvents = ['mouseleave', 'blur'];
  $parent;
  $tooltip;
  popperInstance;
  shown = false;

  // createPopper is @popperjs/core's, which tests replace with a fake.
  constructor($tooltip, { createPopper }) {
    this.$tooltip = $tooltip;
    this.$parent = $tooltip.parentElement;
    this.popperInstance = createPopper(this.$parent, $tooltip, {
      modifiers: [
        {
          name: 'offset',
          options: {
            offset: [0, 8],
          },
        },
      ],
    });
    this.destructors = [];

    // For each show event, add an event listener on the parent element
    //   and store a destructor to call removeEventListener
    //   when the tooltip is destroyed.
    this.showEvents.forEach((event) => {
      const callback = this.show.bind(this);
      this.$parent.addEventListener(event, callback);
      this.destructors.push(() =>
        this.$parent.removeEventListener(event, callback)
      );
    });

    // For each hide event, add an event listener on the parent element
    //   and store a destructor to call removeEventListener
    //   when the tooltip is destroyed.
    this.hideEvents.forEach((event) => {
      const callback = this.hide.bind(this);
      this.$parent.addEventListener(event, callback);
      this.destructors.push(() =>
        this.$parent.removeEventListener(event, callback)
      );
    });

    if (this.$parent.matches(':hover')) {
      this.show();
    }
  }

  // The show method adds the data-show attribute to the tooltip element,
  //   which makes it visible (see CSS).
  show() {
    this.shown = true;
    this.$tooltip.setAttribute('data-show', '');
    this.update();
  }

  // Patching the tooltip element, LiveView removes the attributes the server
  //   didn't render, data-show among them, so a showing tooltip would vanish
  //   whenever the tooltip's parent re-renders. patched() puts data-show back.
  patched() {
    if (this.shown) {
      this.show();
    } else {
      this.update();
    }
  }

  // Update the popper instance so the tooltip position is recalculated.
  update() {
    this.popperInstance?.update();
  }

  // The hide method removes the data-show attribute from the tooltip element,
  //   which makes it invisible (see CSS).
  hide() {
    this.shown = false;
    this.$tooltip.removeAttribute('data-show');
  }

  // The destroy method removes all event listeners
  //   and destroys the popper instance.
  destroy() {
    this.destructors.forEach((destructor) => destructor());
    this.popperInstance?.destroy();
  }
}

// The TooltipHook, for a tooltip element whose parent is what it describes.
// Other code reaches the element's Tooltip as `el.tooltip`.
export function createTooltipHook({ createPopper }) {
  return {
    mounted() {
      this.el.tooltip = new Tooltip(this.el, { createPopper });
    },
    updated() {
      this.el.tooltip?.patched();
    },
    destroyed() {
      this.el.tooltip?.destroy();
    },
  };
}
