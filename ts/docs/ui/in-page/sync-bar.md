# The bar after a sync

**Status: adapted**

Where the app keeps it: the bottom of the screen, wherever you are in the app.

## What MAL-Sync's bar is

A dark bar that slides up from the bottom of the page once a sync is sent: the
title, then the state it is now in, as `Status | Volume: x/y | Chapter: x/y |
Your Score`, with a pink Undo and a pink Wrong? underneath.

- Undo puts the entry back the way it was before this sync.
- Wrong? opens the correction search and undoes the sync.

A bar for a refused write has no Undo, because there is nothing to take back.

## What the app does

The same bar in the app's own overlay: the title, then the same state line, with
Undo and Wrong? in the same pink under it. It appears after a chapter is read to
its end and the entry is bumped.

- Undo restores the entry's previous state, and removes the entry again if this
  sync was what put it on the list.
- Wrong? undoes the sync and opens the correction sheet, so the next read writes
  to the entry you pick.

It stays a few seconds and then folds down to a thin strip, as MAL-Sync's does.

## Why it differs

Not in what it says: the app builds the line from the same fields. It sits over
the app rather than over a site, so it shows over the reader too, which MAL-Sync
only manages inside the site's own fullscreen player.
