# Profile

**Status: adapted**

Where the app keeps it: the block at the top of the app's MAL-Sync settings,
above the section rows.

## What MAL-Sync shows

The picture and name of the signed-in account, the service it is signed in
through (tapping it opens the service picker), and a Logout row. When it is
not signed in it shows a Check button and an Authenticate link that opens that
service's sign-in page.

## What the app shows

A circle with the account's picture when the service gives one; without a
picture it holds the first letter of the account's name, and without a name the
service's own first letter. The account's name sits over the service's name
when the service names the account; before that the service's name stands
alone, and with no service set the block reads `No service set`. A Logout row
sits at the end of the block when the sync mode names a service the app knows.

The account is asked from the bridge, which holds the sign-in and makes the
service's own "who am I" call once per service, then keeps the answer against
that sign-in. The screen only asks and draws.

## Why it differs

Signing in happens on the list sync screen, on a service's tile (see
[List sync](list-sync.md)), so this block offers no Authenticate link and no
service picker of its own; the service it shows is the one the tracking
settings name.

A failed account lookup leaves the block on the service's own letter rather
than showing an empty picture: the sign-in still stands, and the name is only
what the service chose to add.
