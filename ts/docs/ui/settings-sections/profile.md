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

A circle holding the first letter of the service, the service's name, and a
Logout row when the sync layer is set to a service it can sign out of. Nothing
is shown before a service is chosen except "No service set".

The account's own name and picture are not looked up. Because the app only
asks for them on this block and nowhere else, it does not ask at all.

## Why it differs

Signing in happens on the list sync screen, on the tile of each service the app
has a sign-in for (see [List sync](list-sync.md)), so this block offers no
second sign-in for the same account.

A letter stands in for the picture because the picture comes from the service
and the app never asks it.
