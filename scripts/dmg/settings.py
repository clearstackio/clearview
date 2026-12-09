# dmgbuild settings for the ClearView disk image (scripts/build-release.sh passes app and background with -D).
# The window: ClearView on the left, an Applications link on the right, background from background.swift.
import os.path

app = defines["app"]
background = defines["background"]

format = "UDZO"
filesystem = "APFS"
files = [app]
symlinks = {"Applications": "/Applications"}
icon_locations = {os.path.basename(app): (170, 190), "Applications": (490, 190)}
window_rect = ((200, 200), (660, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 128
text_size = 13
# No hide_extensions: it sets com.apple.FinderInfo on the app, which strict signature checks reject.
