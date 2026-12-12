# The chapter list marks and the next-chapter link

**Status: adapted; the link is skipped**

Where the app keeps it: the app's own chapter list, and the reader.

## What MAL-Sync does on the site

Two things, both drawn into the site's own page:

- it walks the site's episode or chapter list and marks the rows up to the
  tracked episode, so the site's own list shows where you are;
- on a title's page it flashes a link to the next episode's page, so a finished
  episode can be followed to the next one without hunting the list.

## What the app does

The app's own chapter list is the list, and it already shows what you have read:
a read chapter is dimmed and carries a grey bar on the left, an unread one keeps
its normal text and the accent bar. The reader moves to the next chapter itself,
and preloads it while the current one is still open, so no next-chapter link is
put on a page.

## Why it differs

The mark in the app's list is the app's own read flag, not the MAL-Sync entry's
progress. Reading a chapter sets the flag and bumps the entry; the entry does not
paint the list. And there is no page to inject a link into: the reader navigates
on its own, so the link has nothing left to do.
