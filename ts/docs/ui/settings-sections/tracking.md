# Tracking

**Status: adapted**

Where the app keeps it: MAL-Sync settings > Tracking, with parts of it under
Progress and Titles and tags.

The app's own Tracking screen, at More > Settings > Tracking, is a separate
page: it holds the Update progress after reading switch, the MAL-Sync row that
opens the tracked list, and the List sync row. It no longer lists trackers of
its own; MAL-Sync's row is the only tracker there, and the tracked list itself
is the MAL-Sync tab, so the app keeps no second trackers screen.

## What MAL-Sync's section holds

- one sign-in row per service, each opening that service's sign-in page;
- the service to sync with, and a second service picker for Simkl;
- split anime and manga, auto-tracking for anime (video, instant, manual) and
  for manga (instant, manual), ask before changing an entry;
- force English titles, write tags back, the local list and its export, the
  keys for sync and for the correction sheet, and a switch for the correction
  on the float button;
- a sub-page listing the websites it is switched on for, with a switch each.

## What the app's Tracking page holds

Sync Mode, Split anime and manga, and Ask before changing an entry are on the
page itself. The other rows with an effect inside the app are on the page they
change:

- auto-tracking for anime and manga, track from the reader and its
  completion percentage, and the delay are under **Progress**;
- force English titles and write tags back are under **Titles and tags**.

## Why it differs

The sign-in rows are not on this page: signing in happens on the list sync
screen, on a service's tile (see [List sync](list-sync.md)), and only AniList
can finish that sign-in there. The second service picker is left out because
progress already goes to every service signed in on that screen, so there is no
second service to nominate.

The keys and the per-website switches belong to a browser: they are shortcuts
on a site's page and switches for which sites the extension wakes up on. In
the app there is no page for a key to act on, so they are not shown. The
app's own keyboard shortcuts are set in its own keyboard shortcuts screen. The
switch for the correction on the float button has no row either: there is no
float button, and the Tracking button on a title's page always opens the
correction sheet.
