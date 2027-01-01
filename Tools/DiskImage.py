import os

format = "UDZO"
files = [os.path.abspath(".build/image/TwinDial.app")]
symlinks = {"Applications": "/Applications"}
background = os.path.abspath(".build/Install.tiff")
icon = os.path.join(files[0], "Contents/Resources/TwinDial.icns")
window_rect = ((180, 160), (560, 320))
icon_locations = {"TwinDial.app": (132, 150), "Applications": (428, 150)}
icon_size = 100
text_size = 13
show_status_bar = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
