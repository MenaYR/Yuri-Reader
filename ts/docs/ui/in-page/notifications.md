# Sync notifications

**Status: adapted**

Where the app keeps it: the bars at the bottom and the top of the screen.

## What MAL-Sync raises

The extension speaks through bars drawn on the page:

- the bottom bar after a sync, with the entry's new state;
- an error bar, red, when a write fails;
- the resume bar, offering to jump back to where you stopped;
- the next-episode bar, a thin strip with a link;
- a fullscreen bar, placed inside the site's own fullscreen player, because a
  fixed page element would not show there.

## What the app does

The app has the same kinds of bar, drawn by the app rather than the page:

- the bottom bar after a sync, with the same text, one line per service it
  reached, and Undo / Wrong?;
- a red bottom bar when an undo fails, and a short message when the panel or the
  entry page cannot save;
- the two questions as Yes / No bars at the top: `Start reading?` (or `Start
  watching?` on a watching title) when a reader opens a chapter of a title that
  has not started yet, and `Set as completed?` with a score dropdown when the
  last chapter is reached.

The bar is an app overlay, so it shows over the reader as well, including in
fullscreen reading; there is no separate fullscreen bar.

## Why it differs

Not in shape: the bars copy MAL-Sync's colours, sizes and slide-down. They are
the app's own overlay because the app, not the site, owns the screen. The resume
bar is not carried: there is no site player whose timeline it would come from.
