# Fuwa design

Fuwa replaces the Plasma application launcher (Kickoff): it takes Kickoff's place in the panel, and its
icon there, Meta and Alt+F1 open a full-screen graph: the user in the centre, the app categories around
it, every app as a dot around its category. Everything Kickoff is used for can be done from Fuwa;
Kickoff itself stays installed and one right-click away.

## Opening and closing

- Meta, Alt+F1 or a click on the launcher icon in the panel opens Fuwa on the screen the mouse pointer
  is on. The same again closes it.
- Fuwa stays loaded in the background so it opens instantly. The graph is laid out again only when
  something in the menu changed.
- The first drawing is the slow one (icon pictures, letters, the graphics context), so it is not left to
  the first opening: shortly after login, and after the menu changed, Fuwa draws itself once unseen
  (fully transparent, below all windows, without mouse or keyboard) in small steps and hides again.
  Opened before that is done, it opens at once and draws the app icons, which the overview does not
  show, a few a frame afterwards.
- With a panel on each screen there is a Fuwa in each. The one on Plasma's first screen loads at login,
  the others when they are first opened (about a second, once), so an unused one costs nothing.
- The opening burst takes about 250 ms. Typing and clicking work immediately, also while it plays.
- Fuwa closes on: Meta, starting something, a click on empty space in the overview, switching to another
  window. Esc first clears the search or zooms out; the next Esc closes.
- Every opening starts fresh: overview, empty search.

## The graph

- **Centre:** the user's avatar and name. Click: user account settings.
- **Categories:** the groups of KDE's own application menu (Development, Games, Graphics, Internet,
  Multimedia, Office, Settings, System, Utilities, Education, Lost & Found). Hiding or moving an app with
  KDE's menu editor changes Fuwa and Kickoff alike. Each category node shows the category icon, its name
  underneath, in its category colour.
- **Apps:** small dots around their category, with faint names in the overview. System Settings pages are
  not dots; search finds them. They stand in the order and shape an opened category has, only closer
  together: 10 or more apps on a ring read A-Z clockwise from 12 o'clock, fewer on a spiral read down
  the right side and up the left. On a ring every name has a line of its own on its side, so it also
  reads in order from top to bottom; the ring grows taller when a side needs more lines. From 48 apps a
  ring is braided: down the right side and up the left the apps take turns on two rows of dots one icon
  apart, outer names pointing out and inner names pointing in, so the eye zig-zags A-Z along the dots.
  The inner names fill the middle a ring leaves empty, so a braid is half as tall as a ring and sits as
  close round its category as its inner names allow. Zooming in with the wheel shows what clicking the
  category shows.
- **Favourites:** the same list as Kickoff's (KDE stores it; changing it in either changes both). They sit
  on a ring a third of the way from the centre to the categories, each in the direction of its own
  category. Where several want the same spot they slide along the ring, packed closely. Shown as plain app
  icons (40 px) with a small name. A favourite is not shown a second time in its category.
- **Favourites coming and going:** added while Fuwa is open, a favourite comes out from under the avatar
  to its place on the ring; removed, it goes back into the centre and vanishes. The other favourites slide
  along the ring, and its category closes or opens the gap about half a second later, when the new layout
  is ready. Fuwa zooms out first if it was zoomed in, so the centre is in view. These motions keep their
  length whatever KDE's animation speed is.
- **Lines:** every line has the colour of the category it belongs to: centre to category, centre to
  favourite, category to app. Category colours are spread around the colour wheel so no two look alike.
- **Newly installed apps** glow softly in their category's colour. The mark is KDE's own (Kickoff shows
  the same): an app counts as new when it appears in the menu for the first time, and stops counting when
  it is started or after three days.
- **Hover:** whatever can be clicked answers the pointer quietly. An app or favourite (its icon or its
  name) gets a faint, soft-edged glow in the accent colour: a round halo behind the icon that flows into
  a pill behind the name, so it follows icon and name whether the name sits beside the icon or under it.
  Its name brightens and its line brightens a little. After about half a second a short description
  fades in under the name. A category's dot, rings, name and line to the
  centre brighten a little; so do the centre's rings (clicking it opens the user's settings).
  Everything fades in (160 ms) and out (260 ms).

## Physics

- WAKE-UP physics only: a moving dot gets its own spring; dots within 350 px of the dragged node also
  push each other. Settled dots sleep and cost nothing. Favourites take part like any dot.
- Whatever is dragged springs back to its place when let go. The layout is never changed by dragging.
- A numbers overlay (frames, physics cost) stays available behind a hidden debug key (F12).

## Zoom

- The mouse wheel zooms toward the pointer. Zooming out stops when the whole graph fits (the opening
  view); zooming in stops at about 3x.
- From about 1.5x the dots fade into app icons, fully icons with larger names at about 2x. The fade
  follows the zoom level, not a timer, so it reverses smoothly when zooming back out.
- The first time an icon is drawn costs more than later frames, so soon after Fuwa shows a new graph
  every icon is drawn once unseen, 8 a frame; the first zoom past 1.5x then has nothing new to draw.
- Clicking a category zooms smoothly onto it, ending at icon level, its apps spread into rings. The
  category in the middle of the screen gets full physics among its apps. Neighbouring categories stay
  visible at the edges as smaller, faded icons.
- While zoomed in, dragging empty space pans; clicking empty space zooms out.

## Search

- Typing anywhere goes into the search field. The search is KDE's own (the one behind Kickoff and
  KRunner), with the user's KRunner plugin settings: apps, System Settings pages, calculator, units,
  files, and so on.
- While typing, a result list replaces the recent row under the search field. Each row shows icon, name
  and, on the right, the category with its colour dot. The first result is highlighted and opens with
  Enter; arrow keys move through the list.
- At the same time the graph dims; matching dots and favourites glow with larger names. The view does not
  move.
- Right-clicking a result that is an app opens the same menu as right-clicking its dot or favourite.
  Other results (settings pages, files) show the actions the search gives them.

## Keyboard

- Any letter goes into the search (see above).
- Without a search, the arrow keys move a highlight to the nearest dot in that direction. Enter starts
  the highlighted app, or zooms onto the highlighted category.
- Esc as described under "Opening and closing".

## Top of the screen

- Search field in the middle, with the placeholder "find an app or setting, or type 2+2".
- Below it the recent row: the 8 most recently used apps from KDE's usage history, newest first, leaving
  out apps pinned to any task manager and favourites. Fewer remain, the row is shorter.
- Top-right: one faint power button. It opens a list: Lock, Sleep, Restart, Shut down, then Log out,
  Switch user, Hibernate. Restart, shut down and log out go through KDE's own confirmation screen.
- No line of key hints, except the first time Fuwa opens; the settings can show it again.

## The taskbar

- Moving the pointer to the bottom edge of the screen shows the panel there. Fuwa's window then leaves
  out the panel's place (as a maximised window does) and drops below the panels' popups, so tooltips and
  window previews show; the graph keeps its size and is only cut off at the bottom. Moving the pointer back
  above the panel covers it again. Clicking a window in the taskbar switches to it, and Fuwa closes as it
  does for any other window.

## Menus

- Right-click an app or favourite: add to or remove from favourites; the app's own actions (four, the rest
  behind "N more"); Pin to Task Manager, Add to Desktop, Add to Panel; Edit Application, Uninstall or
  Manage. Drawn in Fuwa's own style.
- Dropping a dot onto the centre adds it to the favourites. Removing a favourite only through the menu.
- Right-click a category: "Edit in menu editor" (KDE's menu editor, where categories really live).
- Right-click empty space: a small Fuwa menu with "Settings…".
- Apps cannot be dragged out of Fuwa onto the desktop or panel; the menu covers that.

## Look

- Background: the current wallpaper of that screen, blurred and darkened (never the windows behind).
  Supported: a single picture, a slideshow's current picture, and the day/night wallpaper plugin with its
  fixed switch times. Anything else: a plain dark gradient. The picture is checked each time Fuwa opens.
- Font: KDE's fixed-width font.
- Accent colour for the controls (highlights, menus, borders, search line, glow around the centre): KDE's
  accent colour by default, or Fuwa's own blue-violet. Category colours never change.
- Animations follow KDE's global animation speed.

## Settings

KDE's normal settings window for widgets, opened from the right-click menu on empty space or on the
panel icon:

1. The icon in the panel (it starts as the replaced launcher's icon).
2. Show the key hints again.
3. Number of recent apps (0 hides the row).
4. Background darkness.
5. Names on small dots in the overview, on or off.
6. Accent colour: KDE accent (default) or Fuwa blue.

## Kickoff stays reachable, and the failsafe

- Installing puts Fuwa in the place of the application launcher in every panel (Kickoff, or Kicker or
  the dashboard), with that launcher's icon and settings. Fuwa keeps them, so they come back with it.
- Kickoff stays installed: a right-click on Fuwa's panel icon, "Show Alternatives…", switches to Kickoff
  (or Kicker, or the dashboard) and back, the way KDE switches between its own launchers.
- At every login a check looks for a missing or broken Fuwa; if it finds one, it puts the replaced
  launcher back in its place, with its icon and settings, and shows a notification. Meta and Alt+F1 then
  open that launcher. The uninstall script puts it back as well.
- The favourites are KDE's and shared, so a launcher that comes back has the same ones. Only their order
  is kept per launcher, so it can differ.

## Requirements

- No CPU or GPU use while closed, and none while open and nothing moves.
- Dragging stays within the frame budget of a 165 Hz screen.
- Fuwa's own text is English only and will not be translated. Everything that comes from KDE (app names,
  search results, menu entries) follows the system language.

## Not part of Fuwa

- Places, drives and recent files (Kickoff's second tab): Fuwa is not a file manager. Files are still
  found by search.
- An alphabetical "All Applications" list: the graph shows every app and search finds any.
- Packaging (AUR, KDE Store). Fuwa is installed and updated with a script from this repository.

## Project

- Install, update (`git pull` and the script again) and uninstall by script.
- Fuwa's icon (`icons/io.github.tobias2909.fuwa.svg`): the centre and six category nodes in Fuwa's colours on
  its dark background. The install script puts it where KDE looks for app icons, so it shows in
  "Show Alternatives…", "Add Widgets" and the About page. The panel icon is a separate setting.
- `tools/layout_check.py` checks the layout offline: overlaps, A-Z order and time. The first prototype
  (a test of the look and the physics cost) is in the git history before 1.0.
- License GPL-2.0-or-later, because code from KDE's own launchers will be reused.

## How it fits into Plasma (checked on Plasma 6.8)

- **Meta:** Meta and Alt+F1 both belong to Plasma's "Activate Application Launcher" shortcut, which
  activates the first widget on the active screen whose metadata says it provides
  `org.kde.plasma.launchermenu`. Kickoff, Kicker and the dashboard say so, and Fuwa says so too, so in
  their place Fuwa is the launcher and the shortcut stays as KDE ships it. (Fuwa 1.0 took Meta for its
  own widget instead; installing gives it back to the shortcut.) Shortcuts go through kglobalaccel's
  D-Bus interface, the panel through the Plasma scripting API; no config file is edited by hand.
- **In the panel:** the launcher icon is Fuwa's full representation, shown in the panel itself, and there
  is no compact one, so Plasma never opens a popup for it. A click and Plasma's launcher activation open
  Fuwa's own window instead. Plasma sets every applet "expanded" at start and as the focus moves, so Fuwa
  does not react to that.
- **Swapping:** the install script adds Fuwa to the panel, writes the launcher's settings into it (its
  General group and the popup size Plasma keeps for it), moves it to the launcher's place and removes the
  launcher. The way back is the same in reverse. The launcher's type is kept in Fuwa's settings, and
  everything also in a file, for when Fuwa itself is gone from the panel. "Show Alternatives…" also
  copies a widget's settings, so Fuwa's panel icon setting has Kickoff's name for it (`icon`) and the
  icon carries over both ways.
- **Frame rate:** inside the Plasma shell, Qt Quick's own animations (Behavior, NumberAnimation,
  FrameAnimation) can be held at 60 fps when Qt takes a 60 Hz screen as its primary screen. A frame loop
  that is driven by the window's own frame swaps runs at the screen's real rate (165 fps measured).
  Fuwa therefore moves everything (physics, zoom, opening burst, fades) in its own frame loop from
  elapsed time, and stops the loop when nothing moves.
- **Wallpaper:** the widget asks the Plasma shell for each desktop's wallpaper plugin, its settings and
  its screen geometry (Plasma scripting over D-Bus, about 100 ms), and matches the geometry to the screen
  it opens on. The answer is fetched in the background and cached, so opening never waits for it.
- **Updates:** Plasma keeps a widget's loaded QML until the shell restarts, so the update script
  restarts the Plasma shell (the panel blinks once).
