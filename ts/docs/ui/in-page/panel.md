# The panel

**Status: adapted**

Where the app keeps it: the card on a title's own page, under the title (see
[A title's page in the library](../screens/title-page.md)).

## What MAL-Sync's panel is

The panel injected beside the site's chapter or episode list, carrying the
title's tracking controls:

- the score the service shows for the title, drawn as a link to its page;
- Status: the service's list states;
- Volume, for a reading title;
- Chapter, or Episode for a watching one, with the total after it;
- Your Score;
- Add, when the title is not on the list yet.

Every change is written to the service as it is made; nothing waits for a save
button. The fields are re-read from the entry after each sync.

## What the app does

The same controls, as a card under the title on a title's own page: the
service's score as a link, then Status, Volume for reading titles, Chapter, and
Your Score, the last four saving as they change. When the title is not on the
list, the card shows Add instead, and Add puts it on as "Plan to Read".

It wraps onto two or three lines on a phone, because it sits in the width of the
page rather than beside a site's list.

## Why it differs

The card only appears for reading titles, and only once More > Settings >
Tracking carries the MAL-Sync row; a title with no such row has no entry to
show. On a television, an anime title's page has no card: it keeps the
Tracking button and nothing else from MAL-Sync, while a manga keeps the page
above. A failed write puts the field back and says so in a message, where
MAL-Sync's panel only re-reads the entry.
