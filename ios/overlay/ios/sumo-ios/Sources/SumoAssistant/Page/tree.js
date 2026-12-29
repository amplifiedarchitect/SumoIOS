// Copyright 2026 Amplified Architect

// The page as a screen reader would tell it: what each thing is, what it is called and what state it is in. The
// role names are the ones that DevTools uses.

const TAG_ROLES = {
  ARTICLE: 'article', ASIDE: 'complementary', BUTTON: 'button', DETAILS: 'group', DIALOG: 'dialog', FIELDSET: 'group',
  FIGURE: 'figure', FORM: 'form', H1: 'heading', H2: 'heading', H3: 'heading', H4: 'heading', H5: 'heading',
  H6: 'heading', HR: 'separator', IFRAME: 'Iframe', FRAME: 'Iframe', IMG: 'image', LI: 'listitem', MAIN: 'main',
  MENU: 'list', METER: 'meter', NAV: 'navigation', OL: 'list', OPTGROUP: 'group', OPTION: 'option', OUTPUT: 'status',
  PROGRESS: 'progressbar', SEARCH: 'search', SUMMARY: 'DisclosureTriangle', TABLE: 'table', TD: 'cell',
  TEXTAREA: 'textbox', TH: 'columnheader', TR: 'row', UL: 'list', VIDEO: 'Video', AUDIO: 'Audio',
};
const INPUT_ROLES = {
  button: 'button', checkbox: 'checkbox', color: 'ColorWell', date: 'Date', 'datetime-local': 'DateTime', file: 'button',
  image: 'button', month: 'DateTime', number: 'spinbutton', radio: 'radio', range: 'slider', reset: 'button',
  search: 'searchbox', submit: 'button', time: 'InputTime', week: 'DateTime',
};
const NAMED_BY_CONTENT = new Set([
  'button', 'cell', 'checkbox', 'columnheader', 'DisclosureTriangle', 'gridcell', 'heading', 'link', 'menuitem',
  'menuitemcheckbox', 'menuitemradio', 'option', 'radio', 'row', 'rowheader', 'switch', 'tab', 'tooltip', 'treeitem',
]);
const CHECKED_ROLES = new Set(['checkbox', 'menuitemcheckbox', 'menuitemradio', 'radio', 'switch']);
const VALUELESS = new Set(['button', 'checkbox', 'file', 'image', 'radio', 'reset', 'submit']);
const BUTTON_WORDS = { submit: 'Submit', reset: 'Reset', image: 'Submit' };
const PRESS_CURSORS = new Set(['pointer', 'grab', 'move']);

const plain = (text) => text.replace(/\s+/g, ' ').trim();

/** What is drawn under a node: its shadow root, a slot's content, or its children; only the title of closed details. */
function shownChildren(node) {
  if (node.shadowRoot) return node.shadowRoot.childNodes;
  if (node.localName === 'slot') {
    const assigned = node.assignedNodes();
    if (assigned.length) return assigned;
  }
  if (node.localName === 'details' && !node.open) return [...node.children].filter((c) => c.localName === 'summary').slice(0, 1);
  return node.childNodes;
}

function roleOf(element) {
  const given = element.getAttribute('role')?.trim().split(/\s+/)[0].toLowerCase();
  if (given === 'none' || given === 'presentation') return 'generic';
  if (given === 'img') return 'image';
  if (given) return given;
  switch (element.localName) {
    case 'a':
    case 'area':
      return element.hasAttribute('href') ? 'link' : 'generic';
    case 'input':
      return INPUT_ROLES[element.type] ?? (element.hasAttribute('list') ? 'combobox' : 'textbox');
    case 'select':
      return element.multiple || element.size > 1 ? 'listbox' : 'combobox';
    case 'header':
    case 'footer':
      if (element.closest('article, aside, main, nav, section')) return 'generic';
      return element.localName === 'header' ? 'banner' : 'contentinfo';
    case 'section':
      return element.hasAttribute('aria-label') || element.hasAttribute('aria-labelledby') ? 'region' : 'generic';
    case 'svg':
      return element.querySelector(':scope > title') ? 'image' : 'generic';
    default:
      if (element.isContentEditable && !element.parentElement?.isContentEditable) return 'textbox';
      return TAG_ROLES[element.tagName] ?? 'generic';
  }
}

class Tree {
  nodes = [];
  #styles = new Map();

  style(element) {
    let style = this.#styles.get(element);
    if (!style) this.#styles.set(element, (style = getComputedStyle(element)));
    return style;
  }

  /** Hidden with all it holds. (Under `visibility: hidden` a child can still be shown.) */
  isHidden(element) {
    return element.getAttribute('aria-hidden') === 'true' || element.inert || this.style(element).display === 'none';
  }

  /** The words that a node adds to a name. The element that `named` is, and the control that a label names, are not asked for a name of their own. */
  words(node, named, control) {
    if (node.nodeType === Node.TEXT_NODE) {
      return this.style(node.parentElement ?? node.getRootNode().host).visibility === 'visible' ? node.data : '';
    }
    if (node.nodeType !== Node.ELEMENT_NODE || node === control || (node !== named && this.isHidden(node))) return '';
    if (node !== named) {
      const own = node.getAttribute('aria-label') || this.nativeName(node);
      if (own) return ` ${own} `;
      if (node.matches('input, select, textarea')) return ` ${this.valueOf(node) ?? ''} `;
    }
    const inside = [...shownChildren(node)].map((child) => this.words(child, named, control)).join('');
    return this.style(node).display.startsWith('inline') ? inside : ` ${inside} `;
  }

  /** The name that the element's own attributes give it. */
  nativeName(element) {
    switch (element.localName) {
      case 'img':
      case 'area':
        return element.alt;
      case 'svg':
        return element.querySelector(':scope > title')?.textContent ?? '';
      case 'input':
        if (element.type === 'image') return element.alt || element.value || BUTTON_WORDS.image;
        return ['button', 'submit', 'reset'].includes(element.type) ? element.value || (BUTTON_WORDS[element.type] ?? '') : '';
      case 'optgroup':
      case 'option':
        return element.label;
      default:
        return '';
    }
  }

  nameOf(element, role) {
    const by = (element.getAttribute('aria-labelledby') ?? '').split(/\s+/).filter(Boolean);
    const labels = by.map((id) => element.getRootNode().getElementById(id)).filter(Boolean);
    // A form's fields hide its properties behind their names.
    const own = element.localName === 'form' ? [] : (element.labels ?? []);
    const title = { fieldset: 'legend', figure: 'figcaption', table: 'caption' }[element.localName];
    const inner = title && element.querySelector(`:scope > ${title}`);
    return (
      plain(labels.map((label) => this.words(label, label)).join(' ')) ||
      plain(element.getAttribute('aria-label') ?? '') ||
      plain([...own].map((label) => this.words(label, label, element)).join(' ')) ||
      plain(this.nativeName(element)) ||
      (inner ? plain(this.words(inner, inner)) : '') ||
      (NAMED_BY_CONTENT.has(role) ? plain(this.words(element, element)) : '') ||
      plain(['title', 'placeholder', 'aria-placeholder'].map((name) => element.getAttribute(name)).find(Boolean) ?? '')
    );
  }

  valueOf(element) {
    if (element.localName === 'select') return [...element.selectedOptions].map((o) => plain(o.label)).join(', ');
    if (element.localName === 'textarea') return element.value;
    if (element.localName === 'input') {
      if (element.type === 'password') return '•'.repeat(element.value.length);
      return VALUELESS.has(element.type) ? undefined : element.value;
    }
    if (element.isContentEditable) return plain(element.innerText);
    return element.getAttribute('aria-valuetext') ?? element.getAttribute('aria-valuenow') ?? undefined;
  }

  statesOf(element, role) {
    const aria = (name) => element.getAttribute(`aria-${name}`);
    const states = {};
    if (CHECKED_ROLES.has(role)) {
      states.checked = element.indeterminate ? 'mixed' : 'checked' in element ? String(element.checked) : aria('checked') ?? 'false';
    }
    if (aria('pressed')) states.pressed = aria('pressed');
    if (element.matches(':disabled') || element.closest('[aria-disabled=true]')) states.disabled = true;
    if (role === 'DisclosureTriangle') states.expanded = element.parentElement?.open === true;
    else if (aria('expanded')) states.expanded = aria('expanded') === 'true';
    if (element.required || aria('required') === 'true') states.required = true;
    if (element.localName === 'option' ? element.selected : aria('selected') === 'true') states.selected = true;
    if (role === 'heading') states.level = Number(aria('level') ?? element.localName.match(/^h([1-6])$/)?.[1] ?? 2);
    if (role === 'link' && element.href) states.url = String(element.href.baseVal ?? element.href);
    return Object.entries(states).map(([name, value]) => ({ name, value: { type: typeof value, value } }));
  }

  /** Whether an element without a role reacts to a press or a drag. */
  reacts(element) {
    const { cursor } = this.style(element);
    const inherited = element.parentElement && this.style(element.parentElement).cursor === cursor;
    return (
      (PRESS_CURSORS.has(cursor) && !inherited) || element.draggable || element.onclick !== null ||
      element.hasAttribute('onclick') || (element.hasAttribute('tabindex') && element.tabIndex >= 0)
    );
  }

  add(node, role, name, more = {}) {
    const entry = {
      nodeId: String(idOf(node)),
      backendDOMNodeId: idOf(node),
      ignored: false,
      role: { type: 'role', value: role },
      name: { type: 'computedString', value: name },
      ...more,
    };
    this.nodes.push(entry);
    return entry;
  }

  /**
   * Adds a node with what is under it, and answers with the ids that belong in the parent's list. Boxes that say
   * nothing are left out, and so is loose text outside of something that reacts: a phone sends this over Tor.
   */
  visit(node, wantsText) {
    if (node.nodeType === Node.TEXT_NODE) {
      const text = wantsText && plain(this.words(node));
      return text ? [this.add(node, 'StaticText', text).nodeId] : [];
    }
    if (node.nodeType !== Node.ELEMENT_NODE || this.isHidden(node)) return [];
    const role = roleOf(node);
    const shown = this.style(node).visibility === 'visible';
    const name = shown ? this.nameOf(node, role) : '';
    const reacts = shown && role === 'generic' && this.reacts(node);
    if (!shown || (role === 'generic' && !name && !reacts)) return this.under(node, wantsText);

    const value = this.valueOf(node);
    const entry = this.add(node, role, name, {
      properties: this.statesOf(node, role),
      ...(value !== undefined && { value: { type: 'string', value } }),
    });
    entry.childIds = role === 'Iframe' ? [] : this.under(node, wantsText || (reacts && !name));
    return [entry.nodeId];
  }

  under(node, wantsText = false) {
    return [...shownChildren(node)].flatMap((child) => this.visit(child, wantsText));
  }
}

/** With `text`, loose text is in it too. */
function accessibilityTree({ text = false } = {}) {
  const tree = new Tree();
  const root = tree.add(document, 'RootWebArea', document.title, {
    properties: [{ name: 'url', value: { type: 'string', value: location.href } }],
  });
  root.childIds = tree.under(document, text);
  return { nodes: tree.nodes };
}
