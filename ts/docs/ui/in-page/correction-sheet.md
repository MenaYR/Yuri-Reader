# The correction search

**Status: adapted**

Where the app keeps it: the sheet that opens from Wrong? on the after-sync bar,
and from the tracker button on a title's page.

## What MAL-Sync's correction search is

A search drawn over the page, opened when the automatic match is wrong or when
the title could not be matched at all. It shows the entry in force, a search box
holding the cleaned title, and the results; picking one makes it the title's
entry from then on.

The automatic match is a title search, so a title the service lists under another
name matches nothing, and a similar name can match the wrong entry.

## What the app does

The same search as a sheet that rises over the app:

- the entry in force, under a "Matched" heading;
- a search box already holding the cleaned title, with the search already
  running, so the right entry is one tap away;
- the results; picking one keeps it as this title's match and closes the sheet.

The picked match is kept on the title's MAL-Sync row, and the panel and the next
sync read it back, so a corrected title stays corrected.

## Why it differs

It is a sheet rather than a layer over a page, because there is no page under it
to keep visible. The search is the app's own, against the same service.
