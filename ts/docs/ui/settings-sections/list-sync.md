# List sync

**Status: skipped**

## What the section does

It copies list entries between two services: one is picked as the source, the
others follow it, each type (anime, manga) separately. A background switch
lets it run while the browser is open, and the page counts the entries before
it copies them.

## What the app has

None of it. The app's own Sync screen looks similar but does something else:
it backs up the app's library and settings so they can be restored, and it
never writes to a tracking service.

## Why it differs

The copy is a background job that rewrites other services' lists on a timer,
and it belongs to the extension's background worker. The app's tracking writes
one service at a time, from something you did in the app, so a second list
being rewritten behind your back would need a place to run and a rule for what
wins when both were changed by hand. Neither is there yet.
