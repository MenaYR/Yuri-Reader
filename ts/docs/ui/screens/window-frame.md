# The frame and the header

**Status: skipped**

This is not a screen of its own: it is the frame every other screen sat in, and
it is recorded here because a reader looking for its controls will not find
them.

## What MAL-Sync's frame and header carry

The screens run in three shapes: a toolbar popup, a sidebar, or a small window
of its own. Above the screens sits one header: a back arrow, a bookmark icon
that jumps to the list, a search box, the settings gear, a fullscreen icon and
a close icon. The header changes its background once the page is scrolled.

## What the app has

The app's own window and navigation. The list is a tab in the navigation bar;
a title's page and the settings screens are pushed on top of it and come back
with the platform's back gesture or arrow. The search box and the settings
gear are in the list's own header; a title's page has its own header.

## Why it differs

A browser extension owns a window it must open, resize, shut, and fill with a
header of its own, because the browser gives it nothing but a rectangle. The
app has a window and a navigation bar already, so a second set of window
controls would be a second way to do the same things. The bookmark icon is
unneeded too: the list is one tab away.
