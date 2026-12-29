// Copyright 2026 Amplified Architect

// The entry point. The app calls `sumoPage.answer` with a DevTools command and gets its answer as JSON; for the two
// commands that run code, the code comes as a function.

const domains = {
  Runtime: runtime,
  DOM: dom,
  Input: input,
  Accessibility: { getFullAXTree: accessibilityTree },
  Page: { getLayoutMetrics: layoutMetrics },
};

async function answer(method, params, code) {
  const [domain, name] = method.split('.');
  const command = domains[domain]?.[name];
  if (!command) throw new Error(`'${method}' wasn't found`);
  return JSON.stringify(await command(params, code));
}

/** Where this page is in the tab, and where the outermost page is that its scripts reach. */
const place = () => JSON.stringify({ path: pathOf(window), outermost: pathOf(outermost()) });

globalThis.sumoPage = { answer, place };

const report = (event) => webkit.messageHandlers.sumoPage.postMessage({ event, documentId, url: location.href });

report('started');
addEventListener('DOMContentLoaded', () => report('ready'), { once: true });
addEventListener('pagehide', () => report('left'));
addEventListener('pageshow', (event) => event.persisted && report('returned'));
