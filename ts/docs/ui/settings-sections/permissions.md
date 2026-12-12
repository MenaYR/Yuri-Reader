# Permissions

**Status: skipped**

## What the section does

It lists the sites the browser has, and has not, let MAL-Sync read, with a
button to ask again for the missing ones, and a warning banner on the settings
page when something is missing.

## What the app has

None of it, because there is nothing to grant.

## Why it differs

An extension may only read a page after the browser has been given permission
for that site, and that permission can be refused or taken away at any time.
The app fetches everything through its own service and its own extensions, and
the operating system asks for the few things it needs (a folder, network) when
it needs them. A list of sites with a "grant" button would describe a problem
the app cannot have.
