# List sync

**Status: adapted**

Where the app keeps it: MAL-Sync settings > List sync, and a List sync row in
the app's own tracking settings (More > Settings > Tracking), where the services
list used to be.

## What MAL-Sync's page does

It copies list entries between two services. One service is picked as the
source and one or more others follow it, each type (anime, manga) separately: a
new entry, a progress change or a status change on the source is repeated onto
the followers. A background switch lets it keep running while the browser is
open, and the page counts the entries first, so the copy can be checked before
it starts.

## What the app's screen does

It lists the five services the app can sign in to (MyAnimeList, AniList, Kitsu,
Simkl, Trakt), one row each: the service's mark and name, what the app knows
about the account ("Signed in as ..." or "Signed out"), and its own button to
sign in. A line at the top says what the group is for: signing in to more than
one service sends your progress to all of them.

These are the app's own sign-ins, the ones the tracking settings had, not a
second set kept for this screen, so a login made here is a login everywhere in
the app. Kitsu asks for an email and a password; the others open the service's
page in the browser.

The tracked list is still read from one service, the one set as Sync mode under
Tracking. What you do with an entry in the app (a chapter or episode read, a
status changed) is written to every service that is signed in, not only to that
one.

Signing out is drawn but does nothing yet: the button sits greyed out.

## What still differs

MAL-Sync's copy has a master and a slave: every entry in the master gets a
counterpart in the slave, including entries added long before. The app has no
such copying. It writes the progress you make, one entry at a time; it never
rewrites a list, never fills an empty list from another, and never runs that
kind of job in the background.

Joining a service starts its share from that point on. Entries that already sit
on another service's list are not brought over, and a service signed in later
receives only what happens after it joins.

The entry count and the background switch have nothing to count or schedule
here, so that screen holds neither.
