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

Signing in happens in the app's own tracking settings (More > Settings >
Tracking), where each service has a row. Signing in to MAL or AniList there
also signs the sync layer in, so this block must not offer a second sign-in
for the same account.

Signing in to the other services (Kitsu, Simkl, Shikimori, MangaBaka) in that
list does not reach the sync layer, and the sync layer has no sign-in from the
app for them yet. Choosing one of them as the sync service therefore leaves it
signed out, and Logout does not appear.

A letter stands in for the picture because the picture comes from the service
and the app never asks it.
