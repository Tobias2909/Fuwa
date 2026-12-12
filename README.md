<h1><img src="icons/io.github.tobias2909.fuwa.svg" width="40" height="40" align="absmiddle" alt=""> Fuwa</h1>

Fuwa is an app launcher for KDE Plasma that shows your apps as a graph. Press
Meta and they spread out around you, grouped into the categories of your app
menu, each in its own colour, with your favourites close to the centre. Type
to search, or click a category to open it.

I made Fuwa mainly for my own use, so it follows the way I work. It is shared
as it is, in case it helps someone else.

![Fuwa with the favourites around the centre and every category with its apps](docs/screenshots/overview.png)

*The favourites around the centre, every category with its apps, and the
recent apps under the search field.*

## Features

* Fuwa takes the place of your app launcher: its icon in the panel, Meta and
  Alt+F1 open Fuwa over the whole screen, on a blurred copy of your wallpaper
* The categories come from your app menu, so the menu editor sorts Fuwa too
* A click on a category opens it and spreads its apps out at full size
* Search finds apps, System Settings pages and whatever KRunner finds, such as
  `2+2`, and lights up the apps it finds in the graph
* The apps you used last sit under the search field
* Drag the dots around and zoom with the wheel
* A right-click on an app adds it to the favourites or removes it, and shows
  the app's own actions, such as a new private window
* The power button in the corner locks the screen, puts the computer to
  sleep, restarts, shuts down or logs you out
* The pointer at the bottom edge of the screen shows the taskbar
* Settings for the background darkness, the accent colour and the number of
  recent apps

<p>
<img src="docs/screenshots/category.png" width="49%" alt="The Graphics category opened">
<img src="docs/screenshots/search.png" width="49%" alt="A search for edit">
</p>

*An opened category, and a search that lights up the apps it finds.*

## Install

Fuwa needs KDE Plasma 6 with Kirigami Addons and Layer Shell Qt, and Python 3
for its install script. It is made on Plasma 6.8 under Wayland.

```sh
git clone https://github.com/Tobias2909/Fuwa.git
cd Fuwa
./fuwa install
```

This puts Fuwa in the place of the app launcher in your panels, with the same
icon. The classic launcher stays installed: right-click Fuwa's icon and choose
Show Alternatives… to switch to it and back. If Fuwa ever fails to load, a
check at login puts the classic launcher back.

`git pull` and `./fuwa install` update Fuwa, `./fuwa status` shows what is
installed, and `./fuwa uninstall` removes Fuwa and puts the classic launcher
back, with its icon and settings.

## Not an official anything

Fuwa is one person's own widget and is not made by, endorsed by or connected
to KDE.

## License

GPL-2.0-or-later. See [LICENSE](LICENSE).

The screenshots show made-up apps on KDE's wallpapers Hanabi by Krystian
Zajdel, Mountain by Andy Betts and Milky Way by ruvkr, under CC BY-SA 4.0, so
the screenshots are under CC BY-SA 4.0 as well. The astronaut is Plasma's own
avatar picture (CC0).
