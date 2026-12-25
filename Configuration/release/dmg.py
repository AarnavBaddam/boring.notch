"""The window of the disk image, for dmgbuild. Values come from release.sh."""
import os.path

app = defines["app"]  # noqa: F821 (dmgbuild provides it)
name = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
background = defines["picture"]  # noqa: F821

window_rect = ((220, 220), (660, 440))
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = 118
text_size = 13
icon_locations = {name: (172, 212), "Applications": (488, 212)}
