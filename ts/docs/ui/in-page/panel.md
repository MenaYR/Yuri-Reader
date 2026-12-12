# The panel

**Status: adapted**

Where the app keeps it: the card on a title's own page, under the title.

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
service's score as a link, Status, Volume for reading titles, Chapter, and Your
Score, each saving as it changes. When the title is not on the list, the card
shows Add instead, and Add puts it on as "Plan to Read".

It wraps onto two or three lines on a phone, because it sits in the width of the
page rather than beside a site's list.

## Why it differs

The card only appears for reading titles, and only while MAL-Sync is one of the
trackers the app writes through; a title with no such account has no entry to
show. A failed write puts the field back and says so in a message, where
MAL-Sync's panel only re-reads the entry.
