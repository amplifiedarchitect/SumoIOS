// Copyright 2026 Amplified Architect

// This document's nodes and values, by the ids the app holds for them. An id starts with the document's own random
// number, so the app knows the frame of any id, and a new document never answers for an old one.
const documentId = crypto.getRandomValues(new Uint32Array(1))[0] >>> 8;
const firstNode = documentId * 2 ** 20;

let nodeCount = 0;
const nodeIds = new WeakMap();
const nodesById = new Map();
const gone = new FinalizationRegistry((id) => nodesById.delete(id));

function idOf(node) {
  let id = nodeIds.get(node);
  if (id === undefined) {
    id = firstNode + ++nodeCount;
    nodeIds.set(node, id);
    nodesById.set(id, new WeakRef(node));
    gone.register(node, id);
  }
  return id;
}

let valueCount = 0;
const values = new Map();

function hold(value, group) {
  const objectId = `${documentId}.${++valueCount}`;
  values.set(objectId, { value, group });
  return objectId;
}

function held(objectId) {
  const entry = values.get(objectId);
  if (!entry) throw new Error('Could not find object with given id');
  return entry.value;
}

/** The node that a call names: by its id, or by a handle to it. */
function nodeIn({ backendNodeId, nodeId, objectId }) {
  if (objectId !== undefined) {
    const value = held(objectId);
    if (value instanceof Node) return value;
    throw new Error("Object id doesn't reference a Node");
  }
  const node = nodesById.get(backendNodeId ?? nodeId)?.deref();
  if (!node?.isConnected) throw new Error('No node with given id found');
  return node;
}

function elementIn(params) {
  const node = nodeIn(params);
  return node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement ?? document.documentElement;
}

/** A value as DevTools describes it: itself, or a handle to it. */
function remote(value, { returnByValue, objectGroup } = {}) {
  const type = value === null ? 'object' : typeof value;
  if (value === undefined) return { type };
  if (type === 'bigint') return { type, unserializableValue: `${value}n`, description: `${value}n` };
  if (type === 'number' && (!Number.isFinite(value) || Object.is(value, -0))) {
    const text = Object.is(value, -0) ? '-0' : String(value);
    return { type, unserializableValue: text, description: text };
  }
  if (value === null || (type !== 'object' && type !== 'function' && type !== 'symbol')) {
    return { type, value, ...(value === null && { subtype: 'null' }) };
  }
  if (returnByValue) return { type, value: type === 'object' ? JSON.parse(JSON.stringify(value) ?? 'null') : {} };
  const subtype =
    value instanceof Node ? 'node' : Array.isArray(value) ? 'array' : value instanceof Error ? 'error' : undefined;
  return {
    type,
    ...(subtype && { subtype }),
    className: value.constructor?.name ?? 'Object',
    description: subtype === 'error' ? String(value) : (value.constructor?.name ?? type),
    objectId: hold(value, objectGroup),
  };
}

function failure(error) {
  const text = error instanceof Error ? `${error.name}: ${error.message}` : String(error);
  return {
    result: { type: 'object', subtype: 'error', className: error?.name ?? 'Error', description: text },
    exceptionDetails: { exceptionId: 1, text: 'Uncaught', lineNumber: 0, columnNumber: 0, exception: { type: 'object', subtype: 'error', description: text } },
  };
}

async function settle(run, params) {
  try {
    let value = run();
    if (params.awaitPromise) value = await value;
    return { result: remote(value, params) };
  } catch (error) {
    return failure(error);
  }
}

function numberFrom(text) {
  return text.endsWith('n') ? BigInt(text.slice(0, -1)) : Number(text);
}

// The app writes the code of a call into the call itself, so it runs on pages that forbid eval.
const runtime = {
  evaluate: (params, expression) => settle(expression, params),

  callFunctionOn(params, declaration) {
    const self = params.objectId === undefined ? undefined : held(params.objectId);
    const args = (params.arguments ?? []).map((a) => {
      if (a.objectId !== undefined) return held(a.objectId);
      return a.unserializableValue === undefined ? a.value : numberFrom(a.unserializableValue);
    });
    return settle(() => declaration.apply(self, args), params);
  },

  getProperties({ objectId }) {
    const value = held(objectId);
    const objectGroup = values.get(objectId).group;
    const result = Object.entries(Object.getOwnPropertyDescriptors(value)).map(([name, property]) => ({
      name,
      ...('value' in property && { value: remote(property.value, { objectGroup }) }),
      configurable: property.configurable,
      enumerable: property.enumerable,
      writable: property.writable,
      isOwn: true,
    }));
    return { result };
  },

  releaseObject({ objectId }) {
    values.delete(objectId);
    return {};
  },

  releaseObjectGroup({ objectGroup }) {
    for (const [id, entry] of values) if (entry.group === objectGroup) values.delete(id);
    return {};
  },
};

/** A frame's place in the tab: the position of each frame on the way down to it. A page may know this of any frame. */
function pathOf(frame) {
  const path = [];
  for (; frame !== frame.parent; frame = frame.parent) {
    let index = 0;
    while (index < frame.parent.length && frame.parent[index] !== frame) index++;
    path.unshift(index);
  }
  return path;
}

function described(node, depth = 0) {
  const element = node.nodeType === Node.ELEMENT_NODE;
  return {
    nodeId: idOf(node),
    backendNodeId: idOf(node),
    nodeType: node.nodeType,
    nodeName: node.nodeName,
    localName: element ? node.localName : '',
    nodeValue: node.nodeValue ?? '',
    childNodeCount: node.childNodes.length,
    ...(element && { attributes: [...node.attributes].flatMap((a) => [a.name, a.value]) }),
    ...(node === document && { documentURL: location.href, baseURL: document.baseURI }),
    ...(element && node.contentWindow && { framePath: pathOf(node.contentWindow) }),
    ...(depth !== 0 && { children: [...node.childNodes].map((child) => described(child, depth - 1)) }),
  };
}

const quadOf = (x, y, r) => [x + r.left, y + r.top, x + r.right, y + r.top, x + r.right, y + r.bottom, x + r.left, y + r.bottom];

/** The outermost page that this one's scripts reach. Places on the screen are measured from its corner. */
function outermost() {
  let page = window;
  while (page.frameElement) page = page.parent;
  return page;
}

/** Where the content of a frame starts inside the page that holds the frame. */
function contentCorner(frame) {
  const box = frame.getBoundingClientRect();
  const style = getComputedStyle(frame);
  return {
    x: box.left + frame.clientLeft + parseFloat(style.paddingLeft),
    y: box.top + frame.clientTop + parseFloat(style.paddingTop),
  };
}

/** Where this page's corner is on the screen; zoomed in, the screen shows a moved part of the page. */
function corner() {
  const view = outermost().visualViewport;
  let x = -view.offsetLeft;
  let y = -view.offsetTop;
  for (let page = window; page.frameElement; page = page.parent) {
    const inner = contentCorner(page.frameElement);
    x += inner.x;
    y += inner.y;
  }
  return { x, y };
}

function quads(node) {
  let source = node;
  if (node.nodeType !== Node.ELEMENT_NODE) {
    source = document.createRange();
    source.selectNodeContents(node);
  }
  const { x, y } = corner();
  return [...source.getClientRects()].filter((r) => r.width > 0 && r.height > 0).map((r) => quadOf(x, y, r));
}

function boxes(params) {
  const found = quads(nodeIn(params));
  if (found.length === 0) throw new Error('Could not compute content quads.');
  return found;
}

const dom = {
  getDocument: ({ depth = 1 }) => ({ root: described(document, depth) }),
  describeNode: (params) => ({ node: described(nodeIn(params), params.depth ?? 0) }),
  resolveNode: (params) => ({ object: remote(nodeIn(params), params) }),
  getContentQuads: (params) => ({ quads: boxes(params) }),
  getAttributes: (params) => ({ attributes: described(nodeIn(params)).attributes ?? [] }),
  getOuterHTML: (params) => ({ outerHTML: nodeIn(params).outerHTML ?? nodeIn(params).textContent }),
  querySelector: (params) => {
    const found = nodeIn(params).querySelector(params.selector);
    return { nodeId: found ? idOf(found) : 0 };
  },
  querySelectorAll: (params) => ({ nodeIds: [...nodeIn(params).querySelectorAll(params.selector)].map(idOf) }),

  getBoxModel(params) {
    const [border] = boxes(params);
    const { width, height } = elementIn(params).getBoundingClientRect();
    return { model: { content: border, padding: border, border, margin: border, width, height } };
  },

  scrollIntoViewIfNeeded(params) {
    elementIn(params).scrollIntoViewIfNeeded(true);
    return {};
  },

  focus(params) {
    const element = elementIn(params);
    keepMute(element.ownerDocument);
    focus(element);
    return {};
  },
};

function layoutMetrics() {
  const root = document.scrollingElement ?? document.documentElement;
  const view = visualViewport;
  const layout = { pageX: scrollX, pageY: scrollY, clientWidth: root.clientWidth, clientHeight: innerHeight };
  const visual = {
    offsetX: view.offsetLeft,
    offsetY: view.offsetTop,
    pageX: view.pageLeft,
    pageY: view.pageTop,
    clientWidth: view.width,
    clientHeight: view.height,
    scale: view.scale,
  };
  const content = { x: 0, y: 0, width: root.scrollWidth, height: root.scrollHeight };
  return {
    layoutViewport: layout, visualViewport: visual, contentSize: content,
    cssLayoutViewport: layout, cssVisualViewport: visual, cssContentSize: content,
  };
}
