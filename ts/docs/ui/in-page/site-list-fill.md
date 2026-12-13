# Filling the site's own list

**Status: skipped**

Where the app keeps it: nowhere; the app's own list and panel hold the same
values.

## What MAL-Sync fills in

MAL-Sync writes the entry's values where the page already shows the title:

- its own panel's chapter, volume, status and score fields are re-read from the
  entry after every change, so the controls always show what the service holds;
- on MyAnimeList, AniList and Kitsu's own list pages it decorates each row with
  the progress and the next place to continue, from the same entry data.

## What the app does

Nothing is written into any site's controls. The app never runs inside a site's
list page: it keeps the same values in its own list and its own panel, and it
re-reads the entry after each sync so the panel shows the new value in place.

## Why it differs

There is no third-party page to fill. The app's equivalents are its own screens:
the MAL-Sync tab lists the entries, a title's page in the library carries the
panel, and the MAL-Sync tab's entry page carries its update controls. Opening
the entry's page on the service hands it to the browser, and the app puts
nothing into the page there.
