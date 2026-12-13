# The add and score widgets

**Status: adapted**

Where the app keeps it: inside the panel on a title's own page.

## What MAL-Sync puts on the site

Two small pieces beside the site's own list:

- Add, a link that puts the title on the service's list when it is not there
  yet, and disappears once it is;
- the score, the number the service holds for the title, drawn as a link to the
  title's page.

On AniList's own page the same idea is a larger block: episode, volume and score
fields with Add or Update, marked "Provided by MAL-Sync". On a streaming site the
two sit where the site puts its own list actions, so adding a title and reading
its score happen where the site would have offered them.

## What the app does

The same two live in the panel, not beside a site's list: Add when the title is
not on the list, and the score as a link to the entry's page. The MAL-Sync tab's
entry page carries the full update block instead of AniList's injected one.

## Why it differs

There is no site's list to sit beside and no tracker page to draw on. The app
draws the whole title page, so both pieces are part of the panel that page shows.
