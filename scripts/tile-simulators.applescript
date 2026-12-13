-- Divide la pantalla en tres con DeviceHub (Xcode 27+ ya no trae Simulator.app):
--   izquierda: iPhone 17 (users) · mitad: iPhone 17 Pro (admin) · derecha: iPhone 17 Pro Max (aliados)
-- Requiere permiso de Accesibilidad para la terminal. Uso: osascript scripts/tile-simulators.applescript
use framework "AppKit"
use scripting additions
set vf to current application's NSScreen's mainScreen()'s visibleFrame()
set screenW to (item 1 of item 2 of vf) as integer
set screenH to ((item 2 of item 2 of vf) + 33) as integer
set topY to 33
set colW to screenW div 3

tell application "System Events" to tell process "DeviceHub"
	set frontmost to true
	repeat while (count of windows) < 3
		click menu item "New Window" of menu 1 of menu bar item "File" of menu bar 1
		delay 1.5
	end repeat

	-- Cada ventana muestra un dispositivo distinto (filas del sidebar: 2=17, 3=17 Pro, 4=17 Pro Max)
	set wins to {window 1, window 2, window 3}
	set rowsIdx to {2, 3, 4}
	repeat with i from 1 to 3
		set w to item i of wins
		perform action "AXRaise" of w
		delay 0.4
		try
			click menu item "Show Sidebar" of menu 1 of menu bar item "View" of menu bar 1
			delay 0.6
		end try
		try
			select row (item i of rowsIdx) of outline 1 of scroll area 1 of group 1 of splitter group 1 of group 1 of splitter group 1 of group 1 of w
			delay 1
		end try
	end repeat

	-- Al hacer raise las ventanas cambian de orden: se ubican por nombre
	set targets to {{"iPhone 17 –", 0}, {"iPhone 17 Pro –", colW}, {"iPhone 17 Pro Max –", colW * 2}}
	repeat with t in targets
		set w to (first window whose name starts with (item 1 of t))
		perform action "AXRaise" of w
		delay 0.4
		set position of w to {item 2 of t, topY}
		set size of w to {colW, screenH - topY}
		try
			click menu item "Hide Sidebar" of menu 1 of menu bar item "View" of menu bar 1
		end try
		delay 0.3
		try
			click menu item "Zoom to Fit" of menu 1 of menu bar item "View" of menu bar 1
		end try
	end repeat
	return "ok: pantalla dividida en tres"
end tell
