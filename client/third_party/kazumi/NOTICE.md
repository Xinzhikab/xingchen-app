# Kazumi third-party source

These files are copied from Predidit/Kazumi and remain under GPLv3.
They are preserved as the upstream detail-page source while the xingchen
adapter maps its room, source and local metadata model.

Upstream: https://github.com/Predidit/Kazumi

Playback components in client/lib/kazumi/{pages,bean/widget,utils} are
adapted from Predidit/Kazumi commit 7f32341d3e9638f89f954c08556024049a981943
under GPLv3. Changes by the Xingchen project on 2026-12-26 include package
imports, Material bindings, room tabs and a room-specific video_page.dart
adapted from video_page.dart and player_item_panel.dart. See LICENSE.

The danmaku composer is extracted from `lib/pages/player/player_item_panel.dart`.
The destination sheet, settings sheet, player focus hold and their Material
components come from the same commit. Xingchen adapted the imports, room
transport, panel lifecycle and preference storage. The adaptive bottom sheet
also includes MIT-licensed m3e_core code. See `m3e_core.txt`.
