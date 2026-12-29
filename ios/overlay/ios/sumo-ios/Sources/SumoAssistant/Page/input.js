// Copyright 2026 Amplified Architect

// The mouse and the keyboard. WebKit has no way to press a key or a button from outside, so each press is told to
// the page as the events a real one sends, followed by what the browser itself would then do.

const ALT = 1;
const CONTROL = 2;
const META = 4;
const SHIFT = 8;
const BUTTONS = { left: 0, middle: 1, right: 2 };
const DRAG_START = 4;

/** What a press hits: the innermost element at that point, and the point inside its own page. */
function hitAt(x, y) {
  const top = outermost();
  let root = top.document;
  let point = { x: x + top.visualViewport.offsetLeft, y: y + top.visualViewport.offsetTop };
  let target = root.documentElement;
  for (;;) {
    const hit = root.elementFromPoint(point.x, point.y);
    if (!hit || hit === target) return { target, ...point };
    target = hit;
    if (hit.shadowRoot) root = hit.shadowRoot;
    else if (hit.contentWindow) {
      const start = contentCorner(hit);
      point = { x: point.x - start.x, y: point.y - start.y };
      // The page of another site: only its own script can go on from here.
      if (!hit.contentDocument) return { target, ...point, frame: hit };
      root = hit.contentDocument;
      target = root.documentElement;
    }
  }
}

/** The element that has the keyboard. */
function focused() {
  let element = outermost().document.activeElement;
  for (;;) {
    const inner = element?.shadowRoot?.activeElement ?? element?.contentDocument?.activeElement;
    if (!inner) return element ?? document.documentElement;
    element = inner;
  }
}

const parentOf = (node) => node.assignedSlot ?? node.parentElement ?? node.getRootNode().host;

function* upFrom(node) {
  for (let at = node; at; at = parentOf(at)) yield at;
}

const windowOf = (element) => element.ownerDocument.defaultView;

function modifiersOf(bits = 0) {
  return { altKey: !!(bits & ALT), ctrlKey: !!(bits & CONTROL), metaKey: !!(bits & META), shiftKey: !!(bits & SHIFT) };
}

const mouse = { over: null, pressed: null, focus: true, drag: null };

/** Tells an element of a mouse event; false when the page wants nothing more to happen. */
function tell(kind, type, target, at, more = {}) {
  const page = windowOf(target);
  const direct = type.endsWith('enter') || type.endsWith('leave');
  return target.dispatchEvent(
    new page[kind](type, {
      bubbles: !direct, cancelable: !direct, composed: true, view: page,
      clientX: at.x, clientY: at.y, screenX: at.x, screenY: at.y,
      ...(kind === 'PointerEvent' && { pointerId: 1, pointerType: 'mouse', isPrimary: true }),
      ...modifiersOf(at.modifiers), ...more,
    }),
  );
}

function tellBoth(type, target, at, more) {
  const goesOn = tell('PointerEvent', `pointer${type}`, target, at, more);
  return tell('MouseEvent', `mouse${type}`, target, at, more) && goesOn;
}

function hover(target, at) {
  const before = mouse.over;
  if (before === target) return;
  mouse.over = target;
  const now = [...upFrom(target)];
  if (before?.isConnected) {
    tellBoth('out', before, at, { relatedTarget: target });
    for (const left of upFrom(before)) if (!now.includes(left)) tellBoth('leave', left, at);
  }
  tellBoth('over', target, at, { relatedTarget: before });
  for (const entered of now.reverse()) if (!before || !entered.contains(before)) tellBoth('enter', entered, at);
}

/** Keeps the phone's keyboard down for a field that gets the focus, until the user touches it or the focus moves on. */
function mute(event) {
  const field = event.composedPath()[0];
  if (!isEditable(field) || field.inputMode === 'none') return;
  const own = field.getAttribute('inputmode');
  const giveBack = ({ isTrusted }) => {
    if (!isTrusted) return;
    if (own === null) field.removeAttribute('inputmode');
    else field.setAttribute('inputmode', own);
    for (const type of ['pointerdown', 'blur']) field.removeEventListener(type, giveBack);
  };
  field.setAttribute('inputmode', 'none');
  for (const type of ['pointerdown', 'blur']) field.addEventListener(type, giveBack);
}

/** Mutes every field that gets the focus from now on, also from the page itself, until the user touches the page. */
function keepMute(page) {
  page.addEventListener('focus', mute, true);
  page.addEventListener('pointerdown', endMute, true);
}

function endMute({ isTrusted, currentTarget: page }) {
  if (isTrusted) page.removeEventListener('focus', mute, true);
}

const PICKERS = 'select, input[type=date], input[type=datetime-local], input[type=month], input[type=time], input[type=week]';

/** Moves the focus to an element. The phone opens no picker for one that gets it by a message. */
function focus(element) {
  if (!element.matches(PICKERS)) return element.focus({ preventScroll: true });
  const { port1, port2 } = new MessageChannel();
  port1.onmessage = () => element.focus({ preventScroll: true });
  return port2.postMessage(null);
}

function focusFrom(target) {
  for (const element of upFrom(target)) {
    if (element.localName === 'label' && element.control) return focus(element.control);
    if (element.tabIndex >= 0 || element.isContentEditable) {
      focus(element);
      if (element.matches(PICKERS) || element.ownerDocument.activeElement === element) return undefined;
    }
  }
  return focused().blur();
}

const drags = {
  tell: (type, target, at) => tell('DragEvent', type, target, at, { dataTransfer: mouse.drag.data }),

  start(at) {
    const source = [...upFrom(mouse.pressed.target)].find((element) => element.draggable);
    if (!source || Math.hypot(at.x - mouse.pressed.x, at.y - mouse.pressed.y) < DRAG_START) return;
    mouse.drag = { source, data: new (windowOf(source).DataTransfer)() };
    if (!drags.tell('dragstart', source, at)) mouse.drag = null;
  },

  over(target, at) {
    drags.tell('drag', mouse.drag.source, at);
    if (mouse.drag.over !== target) {
      drags.tell('dragenter', target, at);
      if (mouse.drag.over) drags.tell('dragleave', mouse.drag.over, at);
      mouse.drag.over = target;
    }
    mouse.drag.accepted = !drags.tell('dragover', target, at);
  },

  end(target, at) {
    if (mouse.drag.accepted) drags.tell('drop', target, at);
    drags.tell('dragend', mouse.drag.source, at);
    mouse.drag = null;
  },
};

/** A slider follows the mouse; other controls take the press as it is. */
function slide(element, x) {
  if (element.localName !== 'input' || element.type !== 'range' || element.disabled) return;
  const box = element.getBoundingClientRect();
  const low = Number(element.min || 0);
  const high = Number(element.max || 100);
  setValue(element, low + ((high - low) * Math.min(Math.max(x - box.left, 0), box.width)) / box.width);
}

const presses = {
  mouseMoved(target, at) {
    hover(target, at);
    if (mouse.pressed && !mouse.drag) drags.start(at);
    if (mouse.drag) return drags.over(target, at);
    tellBoth('move', target, at, { buttons: at.buttons });
    if (mouse.pressed) slide(mouse.pressed.target, at.x);
  },

  mousePressed(target, at) {
    hover(target, at);
    mouse.pressed = { target, x: at.x, y: at.y };
    const press = { button: at.button, buttons: at.buttons || 1 << at.button, detail: at.clickCount };
    if (tellBoth('down', target, at, press)) focusFrom(target);
    slide(target, at.x);
  },

  mouseReleased(target, at) {
    const pressed = mouse.pressed;
    mouse.pressed = null;
    if (mouse.drag) return drags.end(target, at);
    const release = { button: at.button, detail: at.clickCount };
    tellBoth('up', target, at, release);
    if (at.button === BUTTONS.right) return tell('MouseEvent', 'contextmenu', target, at, release);
    const both = pressed && [...upFrom(pressed.target)].find((element) => element.contains(target));
    if (!both || both.disabled) return undefined;
    tell('PointerEvent', at.button === BUTTONS.left ? 'click' : 'auxclick', both, at, release);
    if (at.clickCount === 2) tell('MouseEvent', 'dblclick', both, at, release);
    return undefined;
  },

  mouseWheel(target, at) {
    const { deltaX, deltaY } = at;
    if (!tell('WheelEvent', 'wheel', target, at, { deltaX, deltaY })) return;
    const scroller = [...upFrom(target)].find((element) => scrolls(element, deltaX, deltaY));
    (scroller ?? windowOf(target)).scrollBy({ left: deltaX, top: deltaY, behavior: 'instant' });
  },
};

/** Whether an element has room left to scroll that way. */
function scrolls(element, deltaX, deltaY) {
  const { overflowX, overflowY } = getComputedStyle(element);
  const moves = (overflow, delta, at, size, all) =>
    delta !== 0 && /auto|scroll/.test(overflow) && (delta > 0 ? at + size < all - 1 : at > 0);
  return (
    moves(overflowX, deltaX, element.scrollLeft, element.clientWidth, element.scrollWidth) ||
    moves(overflowY, deltaY, element.scrollTop, element.clientHeight, element.scrollHeight)
  );
}

/** Sets a control the way its own user interface does, so that the page's framework notices. */
function setValue(element, value) {
  const { set } = Object.getOwnPropertyDescriptor(windowOf(element)[element.constructor.name].prototype, 'value');
  set.call(element, String(value));
  element.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
  element.dispatchEvent(new Event('change', { bubbles: true }));
}

const isEditable = (element) =>
  element.isContentEditable || element.localName === 'textarea' || (element.localName === 'input' && element.selectionStart !== undefined && !isPressed(element));

const isPressed = (element) =>
  element.matches('button, summary, input[type=button], input[type=checkbox], input[type=color], input[type=file], input[type=image], input[type=radio], input[type=reset], input[type=submit]');

function insert(element, text) {
  if (!element.isContentEditable && element.localName !== 'textarea') text = text.replace(/[\r\n]+/g, '');
  if (!text) return;
  const command = element.isContentEditable && text === '\n' ? 'insertLineBreak' : 'insertText';
  if (element.ownerDocument.execCommand(command, false, text)) return;
  // Fields with a picker (a date, a time) take whole values and no typing.
  if ('value' in element && !element.readOnly && !element.disabled) setValue(element, text);
}

function enter(element) {
  if (element.localName === 'a' || isPressed(element)) return element.click();
  if (element.isContentEditable) return element.ownerDocument.execCommand('insertParagraph');
  if (element.localName === 'textarea') return insert(element, '\n');
  const { form } = element;
  if (element.localName !== 'input' || !form) return undefined;
  const submit = [...form.elements].find((control) => control.type === 'submit' || control.type === 'image');
  if (submit) return submit.click();
  const fields = [...form.elements].filter((control) => control.localName === 'input' && isEditable(control));
  return fields.length === 1 ? form.requestSubmit() : undefined;
}

function moveFocus(element, back) {
  const stops = [...allElements('*', element.ownerDocument)].filter(
    (e) => e.tabIndex >= 0 && !e.disabled && e.getClientRects().length > 0 && getComputedStyle(e).visibility === 'visible',
  );
  const next = stops.indexOf(element) + (back ? -1 : 1);
  const stop = stops[(next + stops.length) % stops.length];
  if (!stop) return;
  focus(stop);
  stop.select?.();
}

/** Every element that matches, those in open shadow roots included. */
function* allElements(selector, root) {
  for (const element of root.querySelectorAll('*')) {
    if (element.matches(selector)) yield element;
    if (element.shadowRoot) yield* allElements(selector, element.shadowRoot);
  }
}

/** An arrow key, or Home or End, on the element that has the keyboard. */
function arrow(element, key, shift) {
  const forward = key === 'ArrowRight' || key === 'ArrowDown' || key === 'End';
  const upright = key === 'ArrowUp' || key === 'ArrowDown';
  const whole = key === 'Home' || key === 'End';
  if (element.localName === 'select') return step(element, element.options, forward, whole);
  if (element.type === 'radio') return step(element, radios(element), forward, whole);
  if (element.type === 'range' || (element.type === 'number' && upright)) {
    const up = element.type === 'range' && upright ? !forward : element.type === 'number' ? key === 'ArrowUp' : forward;
    const before = element.value;
    if (whole) element.value = forward ? element.max || 100 : element.min || 0;
    else if (up) element.stepUp();
    else element.stepDown();
    const after = element.value;
    if (after === before) return undefined;
    return setValue(element, after);
  }
  if (isEditable(element)) {
    const unit = whole ? 'lineboundary' : upright ? 'line' : 'character';
    return windowOf(element).getSelection().modify(shift ? 'extend' : 'move', forward ? 'forward' : 'backward', unit);
  }
  return page(element, whole ? (forward ? Infinity : -Infinity) : forward ? 40 : -40, !upright && !whole);
}

const radios = (radio) =>
  [...(radio.form ?? radio.getRootNode()).querySelectorAll('input[type=radio]')].filter((r) => r.name === radio.name && !r.disabled);

/** Goes to the next choice of a list or a group of radio buttons. */
function step(element, choices, forward, whole) {
  const list = [...choices].filter((choice) => !choice.disabled);
  const at = list.findIndex((choice) => choice.selected || choice.checked);
  const next = list[whole ? (forward ? list.length - 1 : 0) : at + (forward ? 1 : -1)];
  if (!next) return;
  if (element.localName === 'select') setValue(element, next.value);
  else {
    next.focus();
    next.click();
  }
}

function page(element, distance, sideways = false) {
  const [deltaX, deltaY] = sideways ? [distance, 0] : [0, distance];
  const scroller = [...upFrom(element)].find((e) => scrolls(e, deltaX, deltaY)) ?? element.ownerDocument.scrollingElement;
  const most = sideways ? scroller.scrollWidth : scroller.scrollHeight;
  const by = Math.min(Math.max(distance, -most), most);
  scroller.scrollBy({ left: sideways ? by : 0, top: sideways ? 0 : by, behavior: 'instant' });
}

const COMMANDS = { a: 'selectAll', b: 'bold', c: 'copy', i: 'italic', u: 'underline', v: 'paste', x: 'cut', y: 'redo', z: 'undo' };

/** What the browser does with a key that the page let through. */
function act(element, key, modifiers) {
  const { shiftKey: shift, ctrlKey, metaKey, altKey } = modifiersOf(modifiers);
  const commands = element.ownerDocument;
  if (ctrlKey || metaKey) {
    const name = key.toLowerCase();
    if (COMMANDS[name]) commands.execCommand(name === 'z' && shift ? 'redo' : COMMANDS[name]);
    else if (key === 'Enter') enter(element);
    else if (key === 'Backspace') {
      windowOf(element).getSelection().modify('extend', 'backward', 'word');
      commands.execCommand('delete');
    }
    return;
  }
  const view = windowOf(element).innerHeight * 0.875;
  if (key === 'Enter' && shift) insert(element, '\n');
  else if (key === 'Enter') enter(element);
  else if (key === 'Backspace') commands.execCommand('delete');
  else if (key === 'Delete') commands.execCommand('forwardDelete');
  else if (key === 'Tab') moveFocus(element, shift);
  else if (key === 'PageDown' || key === 'PageUp') page(element, key === 'PageDown' ? view : -view);
  else if (key === 'Escape') closeDialog(commands);
  else if (key.startsWith('Arrow') || key === 'Home' || key === 'End') {
    if (altKey && element.localName === 'select') return;
    arrow(element, key, shift);
  } else if (key === ' ' && !isEditable(element) && !isPressed(element)) page(element, shift ? -view : view);
}

function closeDialog(owner) {
  const open = [...owner.querySelectorAll('dialog:modal')].at(-1);
  if (open?.dispatchEvent(new Event('cancel', { cancelable: true }))) open.close();
}

const keyboard = { refused: false };

function tellKey(type, element, params, code) {
  const page = windowOf(element);
  const event = new page.KeyboardEvent(type, {
    key: params.key ?? params.text, code: params.code ?? '', keyCode: code, which: code, charCode: type === 'keypress' ? code : 0,
    bubbles: true, cancelable: true, composed: true, view: page, repeat: !!params.autoRepeat, ...modifiersOf(params.modifiers),
  });
  return element.dispatchEvent(event);
}

const keys = {
  keyDown(element, params) {
    const key = params.key === 'Space' ? ' ' : params.key;
    keyboard.refused = !tellKey('keydown', element, { ...params, key }, params.windowsVirtualKeyCode ?? 0);
    if (keyboard.refused) return;
    if (params.text) keys.char(focused(), { ...params, key });
    else if (key.length > 1 || modifiersOf(params.modifiers).ctrlKey || modifiersOf(params.modifiers).metaKey) act(focused(), key, params.modifiers);
  },

  char(element, params) {
    const { text } = params;
    if (keyboard.refused || !text) return;
    const typed = text !== '\t' && text !== '\x1b';
    if (typed && !tellKey('keypress', element, params, text.codePointAt(0))) return;
    if (text === '\r' || text === '\n') act(element, 'Enter', params.modifiers);
    else if (text === '\t') act(element, 'Tab', params.modifiers);
    else if (isEditable(element) || !['button', 'a', 'body', 'html', 'summary'].includes(element.localName)) insert(element, text);
    else act(element, text, params.modifiers);
  },

  keyUp(element, params) {
    const key = params.key === 'Space' ? ' ' : params.key;
    const goesOn = tellKey('keyup', element, { ...params, key }, params.windowsVirtualKeyCode ?? 0);
    if (goesOn && !keyboard.refused && key === ' ' && isPressed(element)) element.click();
  },
};
keys.rawKeyDown = keys.keyDown;

/** The frame of another site that has to take this input instead. */
const elsewhere = (frame, point) => ({ elsewhere: { framePath: pathOf(frame.contentWindow), ...point } });

const input = {
  dispatchMouseEvent(params) {
    const { target, x, y, frame } = hitAt(params.x, params.y);
    if (frame) return elsewhere(frame, { x, y });
    keepMute(target.ownerDocument);
    const button = BUTTONS[params.button] ?? 0;
    presses[params.type](target, { ...params, x, y, button, buttons: params.buttons ?? 0, clickCount: params.clickCount ?? 1 });
    return {};
  },

  dispatchKeyEvent(params) {
    const element = focused();
    if (element.contentWindow && !element.contentDocument) return elsewhere(element);
    keepMute(element.ownerDocument);
    keys[params.type](element, params);
    return {};
  },

  insertText({ text }) {
    const element = focused();
    if (element.contentWindow && !element.contentDocument) return elsewhere(element);
    insert(element, text);
    return {};
  },

  cancelDragging() {
    mouse.drag = null;
    mouse.pressed = null;
    return {};
  },
};
