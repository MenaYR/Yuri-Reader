# The bar after a sync

**Status: adapted**

Where the app keeps it: the bottom of the screen, wherever the app is.

## What MAL-Sync's bar is

A dark bar that slides up from the bottom of the page once a sync is sent: the
title, then the state it is now in, as `Status | Volume: x/y | Chapter: x/y |
Your Score`, with a pink Undo and a pink Wrong? underneath.

- Undo puts the entry back the way it was before this sync.
- Wrong? opens the correction search and undoes the sync.

A bar for a refused write has no Undo, because there is nothing to take back.

## What the app does

The same bar in the app's own overlay: the title, then the same state line, and
under it one short line per service the write reached, such as `AniList:
updated`, `Kitsu: added` or `MyAnimeList: already at chapter 12`. Past four
services the bar keeps three lines and closes with `and 2 more services`.

- Undo restores the entry's previous state, and removes the entry again if this
  sync was what put it on the list. It is left off when the reply shows that no
  service was written to, as when every copy already held the value.
- Wrong? opens the correction sheet and leaves the sync in place, so the next
  read writes to the entry picked there.

When every service refused, the bar turns red and carries the first reason
under the title, with no Undo.

The bar appears after the reader passes the completion share of a chapter's
pages (90 per cent by default), after the player passes its own seen share of an
episode, after the reader's own Send progress button, and after a title is
marked read from its chapter list. It stays a few seconds and then folds down to
a thin strip, as MAL-Sync's does.

## Why it differs

Not in what it says: the app builds the line from the same fields. It sits over
the app rather than over a site, so it shows over the reader too, which MAL-Sync
only manages inside the site's own fullscreen player.

The per-service lines are the app's own: the bridge answers one progress write
for every account it holds, and the bar names each one rather than reporting a
single result.
