// SPDX-License-Identifier: GPL-3.0
// Minimal jQuery stub for MALSync provider code

import { api } from './api';

// Promises started by vendor code (`.ready()` callbacks and `$.ajax` chains),
// so a caller can wait for asynchronous work the page code kicked off.
const pendingWork = new Set<Promise<unknown>>();

// HTML handed to `.prepend(...)` / `.after(...)`, text written through
// `.text(...)`, click handlers registered through `.click(...)`, and input
// values set through `.val(...)`: kept for callers that need to read or drive
// what the vendored page code rendered.
let prependedHtml: string[] = [];
let afterHtml: string[] = [];
let writtenText: { selector: string; text: string }[] = [];
let clickHandlers: { selector: string; handler: Function }[] = [];
const fieldValues = new Map<string, unknown>();

function normalizeSelector(selector: unknown): string {
  return String(selector).replace(/\s+/g, ' ').trim();
}

/// Drops everything captured by the stub so a new flow starts empty.
export function resetJqueryCapture(): void {
  prependedHtml = [];
  afterHtml = [];
  writtenText = [];
  clickHandlers = [];
  fieldValues.clear();
}

/// Takes the HTML blocks passed to `.prepend(...)` since the last reset or
/// take, in the order they were passed.
export function takePrependedHtml(): string[] {
  const html = prependedHtml;
  prependedHtml = [];
  return html;
}

/// Takes the HTML blocks passed to `.after(...)` since the last reset or
/// take, in the order they were passed.
export function takeAfterHtml(): string[] {
  const html = afterHtml;
  afterHtml = [];
  return html;
}

/// Takes the text values set through `.text(...)` since the last reset or
/// take, in the order they were set.
export function takeCapturedText(): string[] {
  const text = writtenText.map(entry => entry.text);
  writtenText = [];
  return text;
}

/// Presets the value an `<input>` selector reports through `.val()`. The
/// vendored Kitsu form reads its email and password this way.
export function setFieldValue(selector: string, value: unknown): void {
  fieldValues.set(normalizeSelector(selector), value);
}

/// Runs the click handlers registered for [selector], as though the form's
/// button had been pressed. Any promise a handler starts is tracked.
export function triggerClick(selector: string): void {
  const key = normalizeSelector(selector);
  const matching = clickHandlers.filter(entry => entry.selector === key);
  for (const entry of matching) {
    try {
      const result = entry.handler.call(makeSelection(selector));
      trackWork(result);
    } catch (error) {
      console.error(error);
    }
  }
}

/// Whether any tracked ready or ajax work is still pending.
export function hasPendingWork(): boolean {
  return pendingWork.size > 0;
}

/// Waits for every pending `.ready()`/ajax promise and any promise those
/// schedule before settling.
export async function settleReady(): Promise<void> {
  while (pendingWork.size > 0) {
    await Promise.all(Array.from(pendingWork));
  }
}

function trackWork(result: unknown): void {
  if (!result || typeof (result as Promise<unknown>).then !== 'function') return;
  const tracked: Promise<unknown> = Promise.resolve(result)
    .then(
      () => undefined,
      () => undefined,
    )
    .then(() => {
      pendingWork.delete(tracked);
    });
  pendingWork.add(tracked);
}

// Kept for the existing ready call site's name.
const trackReady = trackWork;

function makeSelection(selector: any, htmlContent = ''): any {
  const label = typeof selector === 'string' ? selector : String(selector);
  const key = normalizeSelector(label);
  let currentHtml = htmlContent;
  let currentVal: unknown = undefined;
  let currentText = '';
  const props = new Map<string, unknown>();
  const attrs = new Map<string, unknown>();
  const selection: any = {
    val: (content?: unknown) => {
      if (content === undefined) {
        if (fieldValues.has(key)) return fieldValues.get(key);
        return currentVal === undefined ? '' : currentVal;
      }
      currentVal = content;
      fieldValues.set(key, content);
      return selection;
    },
    html: (content?: string) => {
      if (content === undefined) return currentHtml;
      currentHtml = content;
      return selection;
    },
    text: (content?: unknown) => {
      if (content === undefined) return currentText;
      currentText = String(content);
      writtenText.push({ selector: label, text: String(content) });
      return selection;
    },
    prop: (name: string, value?: unknown) => {
      if (value === undefined) return props.get(name) ?? false;
      props.set(name, value);
      return selection;
    },
    attr: (name: string, value?: unknown) => {
      if (value === undefined) return attrs.get(name) ?? '';
      attrs.set(name, value);
      return selection;
    },
    find: () => makeSelection(`${label} >`),
    appendTo: () => selection,
    append: () => selection,
    prepend: (content: any) => {
      if (typeof content === 'string') prependedHtml.push(content);
      else if (content !== undefined && content !== null) prependedHtml.push(String(content));
      return selection;
    },
    after: (content: any) => {
      if (typeof content === 'string') afterHtml.push(content);
      else if (content !== undefined && content !== null) afterHtml.push(String(content));
      return selection;
    },
    remove: () => selection,
    addClass: () => selection,
    removeClass: () => selection,
    css: () => selection,
    slideDown: () => ({ delay: () => ({ queue: () => ({}) }), remove: () => {} }),
    slideUp: () => ({ remove: () => {} }),
    fadeOut: () => ({ remove: () => {} }),
    click: (handler?: Function) => {
      if (typeof handler === 'function') {
        clickHandlers.push({ selector: key, handler });
      } else if (handler === undefined) {
        triggerClick(key);
      }
      return selection;
    },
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
$fn.ajax = (options: any) => {
  const method = String(options?.type || options?.method || 'GET').toUpperCase();
  const request = {
    url: options?.url,
    data: options?.data,
    headers: options?.headers,
  };
  let sent: Promise<any>;
  try {
    sent = api.request.xhr(method, request);
  } catch (error) {
    sent = Promise.reject(error);
  }
  const chain = Promise.resolve(sent).then(async response => {
    const status = response?.status ?? 0;
    const responseText = response?.responseText ?? '';
    let parsed: any = undefined;
    if (typeof responseText === 'string' && responseText) {
      try {
        parsed = JSON.parse(responseText);
      } catch {
        parsed = undefined;
      }
    }
    const ok = status >= 200 && status < 300;
    if (ok) {
      const result = parsed !== undefined ? parsed : responseText;
      if (typeof options?.success === 'function') {
        const maybe = options.success.call(options, result, 'success', response);
        if (maybe && typeof maybe.then === 'function') await maybe;
      }
    } else {
      const failure = {
        status,
        responseJSON: parsed,
        responseText,
      };
      if (typeof options?.error === 'function') {
        const maybe = options.error.call(options, failure, 'error', response);
        if (maybe && typeof maybe.then === 'function') await maybe;
      }
    }
    return response;
  });
  trackWork(chain);
  return chain;
};

// Browser scrolling helper some vendor modules reach for at import time.
$fn.scrollTo = () => undefined;

export const j = {
  $: $fn,
  html: (content: string) => content,
};
export default $fn;
