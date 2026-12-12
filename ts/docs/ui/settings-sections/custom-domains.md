# Custom domains

**Status: skipped**

## What the section does

It adds a site by its address to the set of sites MAL-Sync may read, so its
popup can recognise that a page belongs to a title on the list and offer its
links there. Sites whose address is about to change are added in advance, and
the section shows which ones still need permission.

## What the app has

None of it.

## Why it differs

The section exists to let the popup work on a page the extension was not
written for. There is no page for the app to recognise: a title is opened in
the app itself, so the address it lives at on the web is already known from
the entry and needs no permission.
