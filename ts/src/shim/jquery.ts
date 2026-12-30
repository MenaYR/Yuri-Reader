// SPDX-License-Identifier: GPL-3.0
// Minimal jQuery stub for MALSync provider code

// Promises returned by `.ready()` callbacks, so a caller can wait for vendor
// code that starts asynchronous work as soon as the page is ready.
const readyPromises = new Set<Promise<unknown>>();

// HTML handed to `.prepend(...)` and text written through `.text(...)`, kept
// for callers that need to read what the vendored page code rendered.
let prependedHtml: string[] = [];
let writtenText: { selector: string; text: string }[] = [];

/// Drops everything captured by the stub so a new flow starts empty.
export function resetJqueryCapture(): void {
  prependedHtml = [];
  writtenText = [];
}

/// Takes the HTML blocks passed to `.prepend(...)` since the last reset or
/// take, in the order they were passed.
export function takePrependedHtml(): string[] {
  const html = prependedHtml;
  prependedHtml = [];
  return html;
}

/// Takes the text values set through `.text(...)` since the last reset or
/// take, in the order they were set.
export function takeCapturedText(): string[] {
  const text = writtenText.map(entry => entry.text);
  writtenText = [];
  return text;
}

/// Waits for every `.ready()` callback promise and any promise those callbacks
/// schedule before settling.
export async function settleReady(): Promise<void> {
  while (readyPromises.size > 0) {
    await Promise.all(Array.from(readyPromises));
  }
}

function trackReady(result: unknown): void {
  if (!result || typeof (result as Promise<unknown>).then !== 'function') return;
  const tracked: Promise<unknown> = Promise.resolve(result)
    .then(
      () => undefined,
      () => undefined,
    )
    .then(() => {
      readyPromises.delete(tracked);
    });
  readyPromises.add(tracked);
}

function makeSelection(selector: any, htmlContent = ''): any {
  const label = typeof selector === 'string' ? selector : String(selector);
  let currentHtml = htmlContent;
  const selection: any = {
    val: () => '',
    html: (content?: string) => {
      if (content === undefined) return currentHtml;
      currentHtml = content;
      return selection;
    },
    text: (content?: string) => {
      if (content === undefined) return '';
      writtenText.push({ selector: label, text: String(content) });
      return selection;
    },
    find: () => makeSelection(`${label} >`),
    appendTo: () => selection,
    prepend: (content: any) => {
      if (typeof content === 'string') prependedHtml.push(content);
      else if (content !== undefined && content !== null) prependedHtml.push(String(content));
      return selection;
    },
    after: () => selection,
    remove: () => selection,
    addClass: () => selection,
    removeClass: () => selection,
    css: () => selection,
    slideDown: () => ({ delay: () => ({ queue: () => ({}) }), remove: () => {} }),
    slideUp: () => ({ remove: () => {} }),
    fadeOut: () => ({ remove: () => {} }),
    click: () => selection,
    each: () => selection,
    toArray: () => [],
    ready: (callback: any) => {
      if (typeof callback === 'function') {
        try {
          trackReady(callback());
        } catch (error) {
          // A synchronous failure in a ready callback is the vendor code's to
          // report; the flow itself must still finish and restore globals.
          console.error(error);
        }
      }
      return selection;
    },
    first: () => makeSelection(selector, currentHtml),
    parent: () => makeSelection(`${label} > parent`),
    parentsUntil: () => makeSelection(`${label} > parents`),
    filter: () => makeSelection(`${label} > filtered`),
    attr: () => '',
    length: 0,
    is: () => false,
    hasClass: () => false,
  };
  return selection;
}

function $(selector: any): any {
  if (typeof selector === 'string' && selector.startsWith('<')) {
    return makeSelection(selector, selector);
  }
  return makeSelection(selector);
}

const $fn: any = $;
$fn.each = (obj: any, callback: any) => {
  if (Array.isArray(obj)) {
    obj.forEach((val, i) => callback(i, val));
  } else if (obj) {
    Object.keys(obj).forEach(key => callback(key, obj[key]));
  }
};
$fn.param = (obj: any) => {
  return new URLSearchParams(Object.entries(obj)).toString();
};
$fn.parseHTML = (html: string) => {
  return [{ textContent: html }];
};

export const j = {
  $: $fn,
  html: (content: string) => content,
};
export default $fn;
