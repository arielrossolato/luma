---
type: fix
component: Desktop
packages: [luma-vitals]
highlight: false
---
Summary: Memory protection can't slow down opening apps
Details: Marking the app in use as protected could keep the service that starts apps busy all the time. Luma no longer sets that mark; it still never closes the app you are using to free memory.
